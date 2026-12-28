import 'package:conversation_capture/src/message_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('round-trips a valid join message', () {
    const message = RoomMessage(
      type: 'join',
      payload: {
        'code': 'ABC123',
        'inviteToken': 'invite-secret',
        'name': 'Asha',
        'deviceId': 'device-1',
        'consentAt': 123456,
      },
    );

    final decoded = RoomMessage.decode(message.encode());
    expect(decoded.type, 'join');
    expect(decoded.payload['name'], 'Asha');
  });

  test('rejects malformed JSON, unknown types and incomplete join', () {
    expect(() => RoomMessage.decode('{'), throwsA(isA<ProtocolException>()));
    expect(
      () => RoomMessage.decode('{"type":"launch"}'),
      throwsA(isA<ProtocolException>()),
    );
    expect(
      () => RoomMessage.decode('{"type":"join","code":"ABC"}'),
      throwsA(isA<ProtocolException>()),
    );
  });
}
