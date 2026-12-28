import 'dart:convert';

class ProtocolException implements Exception {
  const ProtocolException(this.message);
  final String message;

  @override
  String toString() => 'ProtocolException: $message';
}

/// Strict JSON message envelope used by the room WebSocket.
class RoomMessage {
  const RoomMessage({required this.type, this.payload = const {}});

  final String type;
  final Map<String, Object?> payload;

  String encode() => jsonEncode({...payload, 'type': type});

  static RoomMessage decode(String raw) {
    late final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException catch (error) {
      throw ProtocolException('invalid JSON: ${error.message}');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const ProtocolException('message must be a JSON object');
    }
    final type = decoded['type'];
    if (type is! String || !_allowedTypes.contains(type)) {
      throw const ProtocolException('unknown or missing message type');
    }
    final payload = Map<String, Object?>.from(decoded)..remove('type');
    _validate(type, payload);
    return RoomMessage(type: type, payload: payload);
  }

  static const _allowedTypes = {
    'join', 'joined', 'ping', 'pong', 'start', 'stop', 'leave', 'removed',
    'status', 'consent', 'error', 'upload_ack', 'waiting', 'approved',
  };

  static void _validate(String type, Map<String, Object?> payload) {
    if (type == 'join') {
      _string(payload, 'code');
      _string(payload, 'inviteToken');
      _string(payload, 'name');
      _string(payload, 'deviceId');
      _integer(payload, 'consentAt');
    } else if (type == 'ping') {
      _integer(payload, 't0');
    } else if (type == 'pong') {
      for (final key in ['t0', 't1', 't2']) {
        _integer(payload, key);
      }
    } else if (type == 'status') {
      _string(payload, 'participantId');
      if (payload['micOn'] is! bool) {
        throw const ProtocolException('micOn must be a boolean');
      }
      _integer(payload, 'lastChunk');
    }
  }

  static void _string(Map<String, Object?> map, String key) {
    if (map[key] is! String || (map[key] as String).trim().isEmpty) {
      throw ProtocolException('$key must be a non-empty string');
    }
  }

  static void _integer(Map<String, Object?> map, String key) {
    if (map[key] is! int) throw ProtocolException('$key must be an integer');
  }
}
