import 'dart:io';

import 'package:conversation_capture/src/chunk_uploader.dart';
import 'package:conversation_capture/src/local_store.dart';
import 'package:conversation_capture/src/room_client.dart';
import 'package:conversation_capture/src/room_server.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart' show databaseFactory;
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show databaseFactoryFfi, sqfliteFfiInit;

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('unacknowledged guest chunk resumes after host starts', () async {
    final temp = await Directory.systemTemp.createTemp('capture-resume-');
    final guestStore = await LocalStore.open('${temp.path}/guest.db');
    final hostStore = await LocalStore.open('${temp.path}/host.db');
    final server = await RoomServer.create(
      hostName: 'Host',
      hostConsentAt: DateTime.now().millisecondsSinceEpoch,
      bindAddress: InternetAddress.loopbackIPv4,
      storageDirectory: Directory('${temp.path}/host-audio'),
      localStore: hostStore,
    );
    final guest = await RoomClient.join(
      invitation: server.inviteFor(InternetAddress.loopbackIPv4),
      roomCode: server.roomCode,
      name: 'Guest',
      deviceId: 'resume-guest',
      consentGiven: true,
      consentAt: DateTime.now().millisecondsSinceEpoch,
    );
    final uploader = ChunkUploader();
    addTearDown(() async {
      uploader.close();
      await guest.close();
      await server.close();
      await guestStore.close();
      await hostStore.close();
      await temp.delete(recursive: true);
    });

    await guestStore.createSession(LocalSession(
      id: guest.sessionId,
      hostName: 'Host',
      roomCode: server.roomCode,
      state: 'lobby',
      createdAt: DateTime.now().millisecondsSinceEpoch,
    ));
    await guestStore.upsertParticipant(LocalParticipant(
      id: guest.participantId,
      sessionId: guest.sessionId,
      name: 'Guest',
      deviceId: 'resume-guest',
      consentAt: DateTime.now().millisecondsSinceEpoch,
      isHost: false,
      approved: true,
      connected: true,
    ));
    final source = File('${temp.path}/guest-audio/000000.pcm');
    await source.parent.create(recursive: true);
    final bytes = [11, 12, 13, 14];
    await source.writeAsBytes(bytes, flush: true);
    await guestStore.recordChunk(LocalChunk(
      sessionId: guest.sessionId,
      participantId: guest.participantId,
      sequence: 0,
      path: source.path,
      startOffsetMicros: 100,
      sha256: sha256.convert(bytes).toString(),
      sizeBytes: bytes.length,
      acknowledged: false,
    ));

    final approval = guest.messages.firstWhere((message) => message.type == 'approved');
    await server.approve(guest.participantId);
    await approval;
    final invitation = server.inviteFor(InternetAddress.loopbackIPv4);
    await expectLater(
      uploader.uploadPending(
        store: guestStore,
        sessionId: guest.sessionId,
        participantId: guest.participantId,
        roomInvitation: invitation,
        token: guest.uploadToken!,
      ),
      throwsA(isA<StateError>()),
    );
    expect(await guestStore.pendingChunks(guest.sessionId, guest.participantId), hasLength(1));

    final started = guest.messages.firstWhere((message) => message.type == 'start');
    await server.start();
    await started;
    await guestStore.setSessionState(guest.sessionId, 'recording');
    await guestStore.saveUploadCredentials(
      guest.sessionId,
      guest.participantId,
      token: guest.uploadToken!,
      roomInvitation: invitation.toString(),
    );
    await uploader.resumePending(guestStore);

    expect(await guestStore.pendingChunks(guest.sessionId, guest.participantId), isEmpty);
    expect(await source.exists(), isFalse);
    expect(
      await File('${server.storageDirectory.path}/${guest.participantId}/000000.pcm')
          .readAsBytes(),
      bytes,
    );
  });
}
