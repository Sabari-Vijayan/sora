import 'dart:io';

import 'package:conversation_capture/src/room_client.dart';
import 'package:conversation_capture/src/room_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('guest waits for host approval and start before it can record', () async {
    final temp = await Directory.systemTemp.createTemp('capture-room-');
    final server = await RoomServer.create(
      hostName: 'Host',
      hostConsentAt: DateTime.now().millisecondsSinceEpoch,
      bindAddress: InternetAddress.loopbackIPv4,
      storageDirectory: temp,
    );
    addTearDown(() async {
      await temp.delete(recursive: true);
    });
    addTearDown(server.close);
    final consentEvent = server.events.firstWhere(
      (event) => event.type == RoomEventType.consented,
    );

    final guest = await RoomClient.join(
      invitation: server.inviteFor(InternetAddress.loopbackIPv4),
      roomCode: server.roomCode,
      name: 'Guest',
      deviceId: 'device-guest',
      consentGiven: true,
      consentAt: DateTime.now().millisecondsSinceEpoch,
    );
    addTearDown(guest.close);
    final event = await consentEvent;

    expect(event.participant.name, 'Guest');
    expect(event.participant.consentAt, greaterThan(0));
    expect(server.participants.last.approved, isFalse);
    expect(guest.canRecord, isFalse);
    expect(guest.uploadToken, isNull);

    final approved = guest.messages.firstWhere((message) => message.type == 'approved');
    await server.approve(guest.participantId);
    await approved;
    expect(guest.uploadToken, isNotEmpty);
    expect(guest.canRecord, isFalse);
    expect(await guest.synchronizeClock(), isA<int>());

    final start = guest.messages.firstWhere((message) => message.type == 'start');
    await server.start();
    await start;
    expect(server.state, RoomState.recording);
    expect(guest.canRecord, isTrue);

    final stop = guest.messages.firstWhere((message) => message.type == 'stop');
    await server.stop();
    await stop;
    expect(server.state, RoomState.uploading);
    expect(guest.canRecord, isFalse);
  });

  test('a late-approved guest receives the active start after approval', () async {
    final temp = await Directory.systemTemp.createTemp('capture-room-late-');
    final server = await RoomServer.create(
      hostName: 'Host',
      hostConsentAt: DateTime.now().millisecondsSinceEpoch,
      bindAddress: InternetAddress.loopbackIPv4,
      storageDirectory: temp,
    );
    addTearDown(() async => temp.delete(recursive: true));
    addTearDown(server.close);

    await server.start();
    final guest = await RoomClient.join(
      invitation: server.inviteFor(InternetAddress.loopbackIPv4),
      roomCode: server.roomCode,
      name: 'Late guest',
      deviceId: 'late-device',
      consentGiven: true,
      consentAt: DateTime.now().millisecondsSinceEpoch,
    );
    addTearDown(guest.close);
    final started = guest.messages.firstWhere((message) => message.type == 'start');
    final approved = guest.messages.firstWhere((message) => message.type == 'approved');
    await server.approve(guest.participantId);
    await approved;
    await started;
    expect(guest.canRecord, isTrue);
  });

  test('wrong room code is rejected before WebSocket join', () async {
    final temp = await Directory.systemTemp.createTemp('capture-room-');
    final server = await RoomServer.create(
      hostName: 'Host',
      hostConsentAt: DateTime.now().millisecondsSinceEpoch,
      bindAddress: InternetAddress.loopbackIPv4,
      storageDirectory: temp,
    );
    addTearDown(() async {
      await temp.delete(recursive: true);
    });
    addTearDown(server.close);

    await expectLater(
      RoomClient.join(
        invitation: server.inviteFor(InternetAddress.loopbackIPv4),
        roomCode: 'ZZZZZZ',
        name: 'Guest',
        deviceId: 'device-guest',
        consentGiven: true,
        consentAt: DateTime.now().millisecondsSinceEpoch,
      ),
      throwsA(anything),
    );
    expect(server.participants, hasLength(1));
  });

  test('a join without a consent timestamp is rejected by the client', () async {
    await expectLater(
      RoomClient.join(
        invitation: Uri.parse('ws://127.0.0.1:1/room?code=ABC123'),
        roomCode: 'ABC123',
        name: 'Guest',
        deviceId: 'device-guest',
        consentGiven: true,
        consentAt: 0,
      ),
      throwsArgumentError,
    );
  });

  test('a guest cannot join before explicitly consenting', () async {
    await expectLater(
      RoomClient.join(
        invitation: Uri.parse('ws://127.0.0.1:1/room?code=ABC123'),
        roomCode: 'ABC123',
        name: 'Guest',
        deviceId: 'device-guest',
        consentGiven: false,
        consentAt: 123,
      ),
      throwsArgumentError,
    );
  });
}
