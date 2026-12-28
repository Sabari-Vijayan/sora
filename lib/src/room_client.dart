import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'local_network.dart';
import 'message_protocol.dart';
import 'time_alignment.dart';

enum GuestRoomState { waiting, lobby, recording, uploading, removed, disconnected }

/// Guest connection. A successful socket connection is only a pending join;
/// recording is enabled only after explicit approval followed by host start.
class RoomClient {
  RoomClient._(this._socket, this.participantId, this.sessionId, this.hostName);

  final WebSocket _socket;
  final String participantId;
  final String sessionId;
  final String hostName;
  final _messages = StreamController<RoomMessage>.broadcast();
  final _states = StreamController<GuestRoomState>.broadcast();
  final Map<int, Completer<ClockPing>> _clockRequests = {};
  StreamSubscription<dynamic>? _subscription;
  GuestRoomState _state = GuestRoomState.waiting;
  String? _uploadToken;
  bool _approved = false;
  bool _hostStarted = false;
  bool _closed = false;

  Stream<RoomMessage> get messages => _messages.stream;
  Stream<GuestRoomState> get states => _states.stream;
  GuestRoomState get state => _state;
  String? get uploadToken => _uploadToken;
  bool get canRecord =>
      _approved && _hostStarted && _state == GuestRoomState.recording && !_closed;

  /// Estimates host wall-clock minus guest wall-clock from low-latency samples.
  Future<int> synchronizeClock({int samples = 5}) async {
    if (samples < 1 || samples > 20) {
      throw ArgumentError.value(samples, 'samples', 'must be between 1 and 20');
    }
    final results = <ClockPing>[];
    for (var index = 0; index < samples; index++) {
      final sent = DateTime.now().microsecondsSinceEpoch;
      final completer = Completer<ClockPing>();
      _clockRequests[sent] = completer;
      _socket.add(jsonEncode({'type': 'ping', 't0': sent}));
      try {
        results.add(await completer.future.timeout(const Duration(seconds: 3)));
      } finally {
        _clockRequests.remove(sent);
      }
      if (index + 1 < samples) await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    return estimateHostOffset(results);
  }

  static Future<RoomClient> join({
    required Uri invitation,
    required String roomCode,
    required String name,
    required String deviceId,
    required bool consentGiven,
    required int consentAt,
  }) async {
    if (!consentGiven) {
      throw ArgumentError.value(consentGiven, 'consentGiven', 'must be true to join');
    }
    final address = InternetAddress.tryParse(invitation.host);
    final inviteToken = invitation.queryParameters['token'];
    if (invitation.scheme != 'ws' ||
        address == null ||
        !isLocalRoomAddress(address) ||
        inviteToken == null ||
        inviteToken.isEmpty) {
      throw ArgumentError.value(
        invitation,
        'invitation',
        'must point to a local IPv4 room and include its invitation token',
      );
    }
    if (name.trim().isEmpty || deviceId.trim().isEmpty || consentAt <= 0) {
      throw ArgumentError('A name, device ID and consent timestamp are required.');
    }
    final socket = await WebSocket.connect(invitation.toString());
    final completer = Completer<RoomClient>();
    late final StreamSubscription<dynamic> handshake;
    RoomClient? client;
    handshake = socket.listen((Object? frame) {
      if (completer.isCompleted) {
        client?._onFrame(frame);
        return;
      }
      if (frame is! String) {
        if (!completer.isCompleted) {
          completer.completeError(const ProtocolException('text message required'));
        }
        unawaited(socket.close(WebSocketStatus.protocolError, 'Text JSON required'));
        return;
      }
      try {
        final message = RoomMessage.decode(frame);
        if (message.type == 'waiting') {
          final id = message.payload['participantId'];
          final sessionId = message.payload['sessionId'];
          final hostName = message.payload['hostName'];
          if (id is! String ||
              id.isEmpty ||
              sessionId is! String ||
              sessionId.isEmpty ||
              hostName is! String ||
              hostName.isEmpty) {
            throw const ProtocolException('waiting message has no participant/session ID');
          }
          client = RoomClient._(socket, id, sessionId, hostName).._subscription = handshake;
          completer.complete(client!);
        } else if (message.type == 'error') {
          final description = message.payload['message'];
          throw ProtocolException(description is String ? description : 'join rejected');
        }
      } on Object catch (error, stack) {
        if (!completer.isCompleted) completer.completeError(error, stack);
      }
    }, onError: (Object error, StackTrace stack) {
      if (!completer.isCompleted) completer.completeError(error, stack);
      client?._messages.addError(error, stack);
      client?._setState(GuestRoomState.disconnected);
    }, onDone: () {
      if (!completer.isCompleted) {
        completer.completeError(const SocketException('Room closed before join completed'));
      }
      client?._setState(GuestRoomState.disconnected);
    });

    socket.add(jsonEncode({
      'type': 'join',
      'code': roomCode.trim().toUpperCase(),
      'inviteToken': inviteToken,
      'name': name.trim(),
      'deviceId': deviceId.trim(),
      'consentAt': consentAt,
    }));

    try {
      return await completer.future.timeout(const Duration(seconds: 10));
    } catch (_) {
      await handshake.cancel();
      await socket.close(WebSocketStatus.normalClosure, 'Join failed');
      rethrow;
    }
  }

  void _onFrame(Object? frame) {
    if (frame is! String) {
      _messages.addError(const ProtocolException('text message required'));
      return;
    }
    try {
      final message = RoomMessage.decode(frame);
      switch (message.type) {
        case 'pong':
          final t0 = message.payload['t0']! as int;
          final request = _clockRequests[t0];
          if (request != null && !request.isCompleted) {
            request.complete(ClockPing(
              guestSentMicros: t0,
              hostReceivedMicros: message.payload['t1']! as int,
              hostSentMicros: message.payload['t2']! as int,
              guestReceivedMicros: DateTime.now().microsecondsSinceEpoch,
            ));
          }
          break;
        case 'approved':
          final token = message.payload['token'];
          final participantId = message.payload['participantId'];
          final roomState = message.payload['state'];
          if (participantId != this.participantId ||
              token is! String ||
              token.isEmpty ||
              (roomState != 'lobby' && roomState != 'recording')) {
            throw const ProtocolException('invalid approval response');
          }
          _uploadToken = token;
          _approved = true;
          _setState(roomState == 'recording'
              ? GuestRoomState.recording
              : GuestRoomState.lobby);
          break;
        case 'start':
          if (!_approved) {
            throw const ProtocolException('received start before host approval');
          }
          _hostStarted = true;
          _setState(GuestRoomState.recording);
          break;
        case 'stop':
          _hostStarted = false;
          _setState(GuestRoomState.uploading);
          break;
        case 'removed':
          _approved = false;
          _hostStarted = false;
          _uploadToken = null;
          _setState(GuestRoomState.removed);
          break;
        default:
          break;
      }
      _messages.add(message);
    } on Object catch (error, stack) {
      _messages.addError(error, stack);
    }
  }

  Future<void> sendStatus({required bool micOn, required int lastChunk}) async {
    if (!canRecord) throw StateError('Recording has not been approved and started.');
    _socket.add(jsonEncode({
      'type': 'status',
      'participantId': participantId,
      'micOn': micOn,
      'lastChunk': lastChunk,
    }));
  }

  Future<void> leave() async {
    if (_closed) return;
    _socket.add(jsonEncode({'type': 'leave'}));
    await close();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final request in _clockRequests.values) {
      if (!request.isCompleted) {
        request.completeError(const SocketException('Room connection closed'));
      }
    }
    _clockRequests.clear();
    await _subscription?.cancel();
    await _socket.close(WebSocketStatus.normalClosure, 'Guest closed room');
    _setState(GuestRoomState.disconnected);
    await _messages.close();
    await _states.close();
  }

  void _setState(GuestRoomState next) {
    if (_state == next) return;
    _state = next;
    if (!_states.isClosed) _states.add(next);
  }
}
