import 'package:conversation_capture/src/room_discovery.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('typed discovery rejects codes outside the host alphabet', () async {
    await expectLater(RoomDiscovery.find('abc123'), throwsArgumentError);
    await expectLater(RoomDiscovery.find('ABCI23'), throwsArgumentError);
    await expectLater(RoomDiscovery.find('ABC12'), throwsArgumentError);
  });
}
