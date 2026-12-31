import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'chunk_vault.dart';
import 'local_network.dart';
import 'room_discovery.dart';
import 'local_store.dart';
import 'message_protocol.dart';

enum RoomState { lobby, recording, uploading, processing, done }

enum RoomEventType { consented, approved, left, removed, status }

class RoomParticipant {
  const RoomParticipant({
    required this.id,
    required this.name,
    required this.deviceId,
    required this.consentAt,
    required this.isHost,
    required this.approved,
    required this.connected,
    this.micOn = false,
    this.lastChunk = -1,
  });

  final String id;
  final String name;
  final String deviceId;
  final int consentAt;
  final bool isHost;
  final bool approved;
  final bool connected;
  final bool micOn;
  final int lastChunk;
}

class RoomEvent {
  const RoomEvent(this.type, this.participant);
  final RoomEventType type;
  final RoomParticipant participant;
}

class _Peer {
  _Peer({
    required this.id,
    required this.name,
    required this.deviceId,
    required this.consentAt,
    required this.socket,
  });

  final String id;
  final String name;
  final String deviceId;
  final int consentAt;
  final WebSocket socket;
  String? token;
  bool approved = false;
  bool connected = true;
  bool micOn = false;
  int lastChunk = -1;

  RoomParticipant snapshot() => RoomParticipant(
    id: id,
    name: name,
    deviceId: deviceId,
    consentAt: consentAt,
    isHost: false,
    approved: approved,
    connected: connected,
    micOn: micOn,
    lastChunk: lastChunk,
  );
}

/// One host-owned LAN room. Joining only creates a pending guest; they receive
/// no upload credential and cannot record until explicit host approval/start.
class RoomServer {
  RoomServer._({
    required this.roomCode,
    required this._joinToken,
    required this.sessionId,
    required this.host,
    required this.hostConsentAt,
    required this.bindAddress,
    required this.storageDirectory,
    required this.chunkVault,
    required this.localStore,
    required HttpServer? server,
    required this.discovery,
  }) : _server = server {
    _server?.listen(_handleRequest);
  }

  static const _codeAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static const _maxWrongCodeAttempts = 5;
  static const _wrongCodeWindow = Duration(minutes: 1);

  final String roomCode;
  final String _joinToken;
  final String sessionId;
  final String host;
  final int hostConsentAt;
  final InternetAddress bindAddress;
  final Directory storageDirectory;
  final ChunkVault chunkVault;
  final LocalStore? localStore;
  final RoomDiscovery? discovery;
  final HttpServer? _server;
  final _peers = <String, _Peer>{};
  final _events = StreamController<RoomEvent>.broadcast();
  final _wrongCodeAttempts = <String, List<DateTime>>{};
  RoomState _state = RoomState.lobby;
  bool _closed = false;

  Stream<RoomEvent> get events => _events.stream;
  RoomState get state => _state;
  int get port => _server?.port ?? 0;
  bool get isSolo => _server == null;
  bool get isClosed => _closed;

  List<RoomParticipant> get participants => [
    RoomParticipant(
      id: 'host',
      name: host,
      deviceId: 'host-device',
      consentAt: hostConsentAt,
      isHost: true,
      approved: true,
      connected: true,
    ),
    ..._peers.values.map((peer) => peer.snapshot()),
  ];

  static Future<RoomServer> create({
    required String hostName,
    required int hostConsentAt,
    required InternetAddress bindAddress,
    required Directory storageDirectory,
    LocalStore? localStore,
    int port = 0,
    bool solo = false,
  }) async {
    final name = hostName.trim();
    if (name.isEmpty) throw ArgumentError.value(hostName, 'hostName');
    if (hostConsentAt <= 0) {
      throw ArgumentError.value(hostConsentAt, 'hostConsentAt');
    }
    if (!solo && !isLocalRoomAddress(bindAddress)) {
      throw ArgumentError.value(
        bindAddress,
        'bindAddress',
        'must be a local IPv4 address',
      );
    }
    final code = solo ? 'Solo' : _newCode();
    final joinToken = _randomSecret(32);
    final id = _randomSecret(18);
    final sessionDirectory = Directory('${storageDirectory.path}/$id');
    await sessionDirectory.create(recursive: true);
    final server = solo ? null : await HttpServer.bind(bindAddress, port);
    RoomDiscovery? discovery;
    try {
      if (server != null)
        discovery = await RoomDiscovery.advertise(
          code: code,
          token: joinToken,
          address: bindAddress,
          roomPort: server.port,
        );
    } on Object {
      await server?.close(force: true);
      rethrow;
    }
    final room = RoomServer._(
      roomCode: code,
      joinToken: joinToken,
      sessionId: id,
      host: name,
      hostConsentAt: hostConsentAt,
      bindAddress: bindAddress,
      storageDirectory: sessionDirectory,
      chunkVault: ChunkVault(sessionDirectory),
      localStore: localStore,
      server: server,
      discovery: discovery,
    );
    var sessionCreated = false;
    try {
      if (localStore != null) {
        await localStore.createSession(
          LocalSession(
            id: id,
            hostName: name,
            roomCode: code,
            state: RoomState.lobby.name,
            createdAt: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        sessionCreated = true;
        await localStore.upsertParticipant(
          LocalParticipant(
            id: 'host',
            sessionId: id,
            name: name,
            deviceId: 'host-device',
            consentAt: hostConsentAt,
            isHost: true,
            approved: true,
            connected: true,
          ),
        );
      }
    } on Object {
      if (sessionCreated) await localStore?.deleteSession(id);
      await room.close();
      rethrow;
    }
    return room;
  }

  /// Use an address from the host's active Wi-Fi/hotspot interface in the QR.
  Uri inviteFor(InternetAddress address) => Uri(
    scheme: 'ws',
    host: address.address,
    port: port,
    path: '/room',
    queryParameters: {'code': roomCode, 'token': _joinToken},
  );

  Future<void> approve(String participantId) async {
    final peer = _requirePeer(participantId);
    if (!peer.connected) throw StateError('Guest is no longer connected.');
    if (_state != RoomState.lobby && _state != RoomState.recording) {
      throw StateError('Guests cannot be approved in state ${_state.name}.');
    }
    if (peer.approved) return;
    peer.approved = true;
    peer.token = _randomSecret(32);
    try {
      await _persistPeer(peer);
    } on Object {
      peer.approved = false;
      peer.token = null;
      rethrow;
    }
    peer.socket.add(
      jsonEncode({
        'type': 'approved',
        'participantId': peer.id,
        'token': peer.token,
        'state': _state.name,
      }),
    );
    if (_state == RoomState.recording) {
      peer.socket.add(jsonEncode({'type': 'start'}));
    }
    _events.add(RoomEvent(RoomEventType.approved, peer.snapshot()));
  }

  Future<void> remove(String participantId) async {
    final peer = _requirePeer(participantId);
    peer.socket.add(jsonEncode({'type': 'removed'}));
    peer.connected = false;
    _peers.remove(participantId);
    await _persistPeer(peer);
    _events.add(RoomEvent(RoomEventType.removed, peer.snapshot()));
    await peer.socket.close(WebSocketStatus.policyViolation, 'Removed by host');
  }

  Future<void> start() async {
    if (_state != RoomState.lobby) {
      throw StateError('Room can start only from the lobby.');
    }
    await localStore?.setSessionState(sessionId, RoomState.recording.name);
    _state = RoomState.recording;
    for (final peer in _peers.values) {
      if (peer.connected && peer.approved) {
        peer.socket.add(jsonEncode({'type': 'start'}));
      }
    }
  }

  Future<void> stop() async {
    if (_state != RoomState.recording) {
      throw StateError('Room can stop only while recording.');
    }
    await localStore?.setSessionState(sessionId, RoomState.uploading.name);
    _state = RoomState.uploading;
    for (final peer in _peers.values) {
      if (peer.connected && peer.approved) {
        peer.socket.add(jsonEncode({'type': 'stop'}));
      }
    }
  }

  Future<void> close() async {
    if (_closed) return;
    Object? persistenceError;
    if (_state == RoomState.recording) {
      try {
        await localStore?.setSessionState(sessionId, RoomState.uploading.name);
      } on Object catch (error) {
        persistenceError = error;
      }
      _state = RoomState.uploading;
      for (final peer in _peers.values) {
        if (peer.connected && peer.approved) {
          peer.socket.add(jsonEncode({'type': 'stop'}));
        }
      }
    }
    _closed = true;
    await discovery?.close();
    for (final peer in _peers.values.toList()) {
      final wasConnected = peer.connected;
      peer.connected = false;
      try {
        await _persistPeer(peer);
      } on Object catch (error) {
        persistenceError ??= error;
      }
      if (wasConnected) {
        await peer.socket.close(WebSocketStatus.goingAway, 'Room closed');
      }
    }
    _peers.clear();
    await _server?.close(force: true);
    await _events.close();
    if (persistenceError != null) throw persistenceError;
  }

  _Peer _requirePeer(String id) {
    final peer = _peers[id];
    if (peer == null) throw StateError('Unknown guest.');
    return peer;
  }

  Future<void> _handleChunkRequest(HttpRequest request) async {
    try {
      if (request.method != 'PUT') {
        await _writeJson(request.response, HttpStatus.methodNotAllowed, {
          'error': 'PUT required',
        });
        return;
      }
      final segments = request.uri.pathSegments;
      if (segments.length != 3 || segments[0] != 'chunks') {
        await _writeJson(request.response, HttpStatus.notFound, {
          'error': 'not found',
        });
        return;
      }
      final participantId = segments[1];
      final sequence = int.tryParse(segments[2]);
      final peer = _peers[participantId];
      final suppliedToken = request.headers.value('X-Join-Token');
      if (peer == null ||
          !peer.approved ||
          peer.token == null ||
          suppliedToken == null ||
          !_constantTimeEquals(peer.token!, suppliedToken)) {
        await _writeJson(request.response, HttpStatus.unauthorized, {
          'error': 'invalid participant credentials',
        });
        return;
      }
      if (_state != RoomState.recording && _state != RoomState.uploading) {
        await _writeJson(request.response, HttpStatus.conflict, {
          'error': 'room is not accepting audio chunks',
        });
        return;
      }
      final offset = int.tryParse(
        request.headers.value('X-Chunk-Start-Offset-Micros') ?? '',
      );
      final checksum = request.headers.value('X-Chunk-SHA256');
      if (sequence == null || offset == null || checksum == null) {
        await _writeJson(request.response, HttpStatus.badRequest, {
          'error': 'sequence and chunk headers are required',
        });
        return;
      }

      final bytes = await _readChunkBody(request);
      final stored = await chunkVault.store(
        participantId: participantId,
        sequence: sequence,
        startOffsetMicros: offset,
        expectedSha256: checksum,
        bytes: bytes,
      );
      try {
        await localStore?.recordChunk(
          LocalChunk(
            sessionId: sessionId,
            participantId: participantId,
            sequence: sequence,
            path: stored.path,
            startOffsetMicros: offset,
            sha256: stored.sha256,
            sizeBytes: stored.sizeBytes,
            acknowledged: true,
          ),
        );
      } on StateError {
        throw const ChunkConflictException(
          'chunk sequence was previously stored with different metadata',
        );
      }
      await _writeJson(
        request.response,
        stored.duplicate ? HttpStatus.ok : HttpStatus.created,
        {
          'ok': true,
          'duplicate': stored.duplicate,
          'sequence': sequence,
          'sha256': stored.sha256,
        },
      );
    } on _ChunkTooLarge {
      await _writeJson(request.response, 413, {
        'error': 'chunk exceeds the maximum size',
      });
    } on ChunkIntegrityException catch (error) {
      await _writeJson(request.response, HttpStatus.badRequest, {
        'error': error.message,
      });
    } on ChunkConflictException catch (error) {
      await _writeJson(request.response, HttpStatus.conflict, {
        'error': error.message,
      });
    } on Object {
      await _writeJson(request.response, HttpStatus.internalServerError, {
        'error': 'chunk could not be stored',
      });
    }
  }

  Future<List<int>> _readChunkBody(HttpRequest request) async {
    final output = BytesBuilder(copy: false);
    var length = 0;
    await for (final part in request) {
      length += part.length;
      if (length > ChunkVault.maxChunkBytes) throw const _ChunkTooLarge();
      output.add(part);
    }
    return output.takeBytes();
  }

  Future<void> _writeJson(
    HttpResponse response,
    int status,
    Map<String, Object?> body,
  ) async {
    response.statusCode = status;
    response.headers.contentType = ContentType.json;
    response.headers.set('Cache-Control', 'no-store');
    response.write(jsonEncode(body));
    await response.close();
  }

  bool _constantTimeEquals(String left, String right) {
    var difference = left.length ^ right.length;
    final length = max(left.length, right.length);
    for (var index = 0; index < length; index++) {
      final a = index < left.length ? left.codeUnitAt(index) : 0;
      final b = index < right.length ? right.codeUnitAt(index) : 0;
      difference |= a ^ b;
    }
    return difference == 0;
  }

  void _handleRequest(HttpRequest request) {
    if (_closed) {
      request.response.statusCode = HttpStatus.gone;
      unawaited(request.response.close());
      return;
    }
    if (request.uri.path.startsWith('/chunks/')) {
      unawaited(_handleChunkRequest(request));
      return;
    }
    if (request.uri.path != '/room' || request.method != 'GET') {
      request.response.statusCode = HttpStatus.notFound;
      unawaited(request.response.close());
      return;
    }
    if (request.uri.queryParameters['code'] != roomCode ||
        request.uri.queryParameters['token'] != _joinToken) {
      if (!_allowWrongCode(request.connectionInfo?.remoteAddress)) {
        request.response.statusCode = HttpStatus.tooManyRequests;
      } else {
        request.response.statusCode = HttpStatus.forbidden;
      }
      unawaited(request.response.close());
      return;
    }
    if (_state != RoomState.lobby && _state != RoomState.recording) {
      request.response.statusCode = HttpStatus.conflict;
      unawaited(request.response.close());
      return;
    }
    unawaited(_acceptWebSocket(request));
  }

  bool _allowWrongCode(InternetAddress? address) {
    if (address == null) return false;
    final now = DateTime.now();
    final attempts = _wrongCodeAttempts.putIfAbsent(address.address, () => []);
    attempts.removeWhere((time) => now.difference(time) > _wrongCodeWindow);
    if (attempts.length >= _maxWrongCodeAttempts) return false;
    attempts.add(now);
    return true;
  }

  Future<void> _acceptWebSocket(HttpRequest request) async {
    final socket = await WebSocketTransformer.upgrade(request);
    var joined = false;
    var joining = false;
    _Peer? peer;
    socket.listen(
      (Object? frame) {
        if (frame is! String) {
          socket.close(WebSocketStatus.unsupportedData, 'Text JSON required');
          return;
        }
        if (frame.length > 64 * 1024) {
          socket.close(
            WebSocketStatus.messageTooBig,
            'Room message is too large',
          );
          return;
        }
        try {
          final message = RoomMessage.decode(frame);
          if (!joined) {
            if (joining) {
              throw const ProtocolException('join is still being processed');
            }
            if (message.type != 'join') {
              throw const ProtocolException('join must be the first message');
            }
            joining = true;
            unawaited(
              _join(message, socket).then(
                (createdPeer) {
                  peer = createdPeer;
                  joined = true;
                },
                onError: (Object error) {
                  final description = error is ProtocolException
                      ? error.message
                      : 'Unable to save participant locally';
                  socket.add(
                    jsonEncode({'type': 'error', 'message': description}),
                  );
                  socket.close(WebSocketStatus.protocolError, 'Join rejected');
                },
              ),
            );
            return;
          }
          _handlePeerMessage(peer!, message);
        } on ProtocolException catch (error) {
          socket.add(jsonEncode({'type': 'error', 'message': error.message}));
          socket.close(WebSocketStatus.protocolError, 'Invalid room message');
        } on StateError catch (error) {
          socket.add(jsonEncode({'type': 'error', 'message': error.message}));
        }
      },
      onDone: () {
        final current = peer;
        if (current != null && _peers.containsKey(current.id)) {
          current.connected = false;
          unawaited(_persistPeer(current));
          _events.add(RoomEvent(RoomEventType.left, current.snapshot()));
        }
      },
      onError: (_) {
        final current = peer;
        if (current != null && _peers.containsKey(current.id)) {
          current.connected = false;
          unawaited(_persistPeer(current));
          _events.add(RoomEvent(RoomEventType.left, current.snapshot()));
        }
      },
      cancelOnError: true,
    );
  }

  Future<_Peer> _join(RoomMessage message, WebSocket socket) async {
    if (message.payload['code'] != roomCode ||
        message.payload['inviteToken'] != _joinToken) {
      throw const ProtocolException('room invitation is not valid');
    }
    final name = (message.payload['name']! as String).trim();
    final deviceId = (message.payload['deviceId']! as String).trim();
    final consentAt = message.payload['consentAt']! as int;
    if (name.length > 80 || deviceId.length > 128) {
      throw const ProtocolException('name or deviceId is too long');
    }
    if (consentAt <= 0) {
      throw const ProtocolException('a recorded consent timestamp is required');
    }
    if (_peers.values.any(
      (other) => other.connected && other.deviceId == deviceId,
    )) {
      throw const ProtocolException('this device has already joined');
    }
    final peer = _Peer(
      id: _randomSecret(12),
      name: name,
      deviceId: deviceId,
      consentAt: consentAt,
      socket: socket,
    );
    await localStore?.upsertParticipant(
      LocalParticipant(
        id: peer.id,
        sessionId: sessionId,
        name: peer.name,
        deviceId: peer.deviceId,
        consentAt: peer.consentAt,
        isHost: false,
        approved: false,
        connected: true,
      ),
    );
    _peers[peer.id] = peer;
    socket.add(
      jsonEncode({
        'type': 'waiting',
        'participantId': peer.id,
        'sessionId': sessionId,
        'hostName': host,
        'state': _state.name,
      }),
    );
    _events.add(RoomEvent(RoomEventType.consented, peer.snapshot()));
    return peer;
  }

  Future<void> _persistPeer(_Peer peer) async {
    await localStore?.upsertParticipant(
      LocalParticipant(
        id: peer.id,
        sessionId: sessionId,
        name: peer.name,
        deviceId: peer.deviceId,
        consentAt: peer.consentAt,
        isHost: false,
        approved: peer.approved,
        connected: peer.connected,
      ),
    );
  }

  void _handlePeerMessage(_Peer peer, RoomMessage message) {
    switch (message.type) {
      case 'ping':
        final t0 = message.payload['t0']! as int;
        final t1 = DateTime.now().microsecondsSinceEpoch;
        final t2 = DateTime.now().microsecondsSinceEpoch;
        peer.socket.add(
          jsonEncode({'type': 'pong', 't0': t0, 't1': t1, 't2': t2}),
        );
        break;
      case 'leave':
        peer.connected = false;
        unawaited(_persistPeer(peer));
        _events.add(RoomEvent(RoomEventType.left, peer.snapshot()));
        unawaited(
          peer.socket.close(WebSocketStatus.normalClosure, 'Guest left'),
        );
        break;
      case 'status':
        if (!peer.approved || _state != RoomState.recording) {
          throw StateError(
            'status is accepted only for an approved active guest',
          );
        }
        if (message.payload['participantId'] != peer.id) {
          throw const ProtocolException(
            'participant ID does not match this connection',
          );
        }
        peer.micOn = message.payload['micOn']! as bool;
        peer.lastChunk = message.payload['lastChunk']! as int;
        unawaited(_persistPeer(peer));
        _events.add(RoomEvent(RoomEventType.status, peer.snapshot()));
        break;
      default:
        throw ProtocolException('${message.type} is not valid from a guest');
    }
  }

  static String _newCode() {
    final random = Random.secure();
    return List.generate(
      6,
      (_) => _codeAlphabet[random.nextInt(_codeAlphabet.length)],
    ).join();
  }

  static String _randomSecret(int length) {
    final random = Random.secure();
    final values = List<int>.generate(length, (_) => random.nextInt(256));
    return base64UrlEncode(values).replaceAll('=', '');
  }
}

class _ChunkTooLarge implements Exception {
  const _ChunkTooLarge();
}
