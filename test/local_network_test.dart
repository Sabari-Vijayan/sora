import 'dart:io';

import 'package:conversation_capture/src/local_network.dart';
import 'package:conversation_capture/src/room_client.dart';
import 'package:conversation_capture/src/room_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('room addresses accept private LAN and loopback, reject public IPs', () {
    expect(isLocalRoomAddress(InternetAddress('10.4.0.1')), isTrue);
    expect(isLocalRoomAddress(InternetAddress('172.20.4.1')), isTrue);
    expect(isLocalRoomAddress(InternetAddress('192.168.1.20')), isTrue);
    expect(isLocalRoomAddress(InternetAddress.loopbackIPv4), isTrue);
    expect(isLocalRoomAddress(InternetAddress('8.8.8.8')), isFalse);
  });

  test('server cannot bind to a public address', () async {
    await expectLater(
      RoomServer.create(
        hostName: 'Host',
        hostConsentAt: DateTime.now().millisecondsSinceEpoch,
        bindAddress: InternetAddress('8.8.8.8'),
        storageDirectory: Directory.systemTemp,
      ),
      throwsArgumentError,
    );
  });

  test('guest cannot connect to a public address', () async {
    await expectLater(
      RoomClient.join(
        invitation: Uri.parse('ws://8.8.8.8:8080/room?code=ABC123'),
        roomCode: 'ABC123',
        name: 'Guest',
        deviceId: 'device',
        consentGiven: true,
        consentAt: DateTime.now().millisecondsSinceEpoch,
      ),
      throwsArgumentError,
    );
  });

  test('guest invitation requires the random host token', () async {
    await expectLater(
      RoomClient.join(
        invitation: Uri.parse('ws://192.168.1.20:8080/room?code=ABC123'),
        roomCode: 'ABC123',
        name: 'Guest',
        deviceId: 'device',
        consentGiven: true,
        consentAt: DateTime.now().millisecondsSinceEpoch,
      ),
      throwsArgumentError,
    );
  });
}
