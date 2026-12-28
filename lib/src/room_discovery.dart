import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'local_network.dart';

/// Small LAN-only UDP discovery endpoint for typed room codes.
/// The invitation QR remains the fallback on networks that block broadcasts.
class RoomDiscovery {
  RoomDiscovery._(this._socket, this._code, this._token, this._address, this._port) {
    _subscription = _socket.listen(_respond);
  }

  static const port = 43187;
  final RawDatagramSocket _socket;
  final String _code;
  final String _token;
  final String _address;
  final int _port;
  final _requestsByAddress = <String, List<DateTime>>{};
  late final StreamSubscription<RawSocketEvent> _subscription;
  bool _closed = false;

  static Future<RoomDiscovery> advertise({
    required String code,
    required String token,
    required InternetAddress address,
    required int roomPort,
  }) async {
    final socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      port,
      reuseAddress: true,
    );
    return RoomDiscovery._(socket, code, token, address.address, roomPort);
  }

  void _respond(RawSocketEvent event) {
    if (event != RawSocketEvent.read || _closed) return;
    while (true) {
      final datagram = _socket.receive();
      if (datagram == null) break;
      try {
        final request = jsonDecode(utf8.decode(datagram.data));
        if (request is! Map<String, dynamic> || request['type'] != 'discover') {
          continue;
        }
        final now = DateTime.now();
        if (_requestsByAddress.length > 512) {
          _requestsByAddress.removeWhere((_, times) =>
              times.isEmpty || now.difference(times.last) > const Duration(minutes: 1));
        }
        final requests = _requestsByAddress.putIfAbsent(
          datagram.address.address,
          () => <DateTime>[],
        )..removeWhere((time) => now.difference(time) > const Duration(minutes: 1));
        if (requests.length >= 10) continue;
        requests.add(now);
        if (request['code'] != _code) continue;
        final response = utf8.encode(jsonEncode({
          'type': 'room',
          'code': _code,
          'token': _token,
          'host': _address,
          'port': _port,
        }));
        _socket.send(response, datagram.address, datagram.port);
      } on Object {
        // Ignore malformed broadcast packets; discovery is unauthenticated.
      }
    }
  }

  static Future<Uri> find(String code, {Duration timeout = const Duration(seconds: 4)}) async {
    final normalized = code.trim().toUpperCase();
    if (!RegExp(r'^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$').hasMatch(normalized)) {
      throw ArgumentError.value(code, 'code', 'must be a six-character room code');
    }
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    socket.broadcastEnabled = true;
    final completer = Completer<Uri>();
    late final StreamSubscription<RawSocketEvent> subscription;
    subscription = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      Datagram? datagram;
      while ((datagram = socket.receive()) != null) {
        try {
          final response = jsonDecode(utf8.decode(datagram!.data));
          if (response is! Map<String, dynamic> ||
              response['type'] != 'room' ||
              response['code'] != normalized ||
              response['token'] is! String ||
              (response['token'] as String).isEmpty ||
              response['host'] is! String ||
              response['port'] is! int) continue;
          final host = InternetAddress.tryParse(response['host'] as String);
          final port = response['port'] as int;
          if (host == null || !isLocalRoomAddress(host) || port < 1 || port > 65535) continue;
          if (!completer.isCompleted) {
            completer.complete(Uri(
              scheme: 'ws',
              host: host.address,
              port: port,
              path: '/room',
              queryParameters: {
                'code': normalized,
                'token': response['token'] as String,
              },
            ));
          }
        } on Object {
          // Ignore unrelated/malformed local broadcast traffic.
        }
      }
    });
    try {
      socket.send(
        utf8.encode(jsonEncode({'type': 'discover', 'code': normalized})),
        InternetAddress('255.255.255.255'),
        port,
      );
      return await completer.future.timeout(timeout);
    } on TimeoutException {
      throw const SocketException('Room not found on this Wi-Fi or hotspot. Try the host QR code.');
    } finally {
      await subscription.cancel();
      socket.close();
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _subscription.cancel();
    _socket.close();
  }
}
