import 'package:conversation_capture/src/local_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart' show databaseFactory;
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show databaseFactoryFfi, inMemoryDatabasePath, sqfliteFfiInit;

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('persists sessions, consented participants, and resumable chunk state',
      () async {
    final store = await LocalStore.open(inMemoryDatabasePath);
    addTearDown(store.close);
    const session = LocalSession(
      id: 'session-1',
      hostName: 'Host',
      roomCode: 'ABC123',
      state: 'lobby',
      createdAt: 1000,
    );
    await store.createSession(session);
    await store.upsertParticipant(const LocalParticipant(
      id: 'host',
      sessionId: 'session-1',
      name: 'Host',
      deviceId: 'host-device',
      consentAt: 1000,
      isHost: true,
      approved: true,
      connected: true,
    ));
    await store.upsertParticipant(const LocalParticipant(
      id: 'guest-1',
      sessionId: 'session-1',
      name: 'Guest',
      deviceId: 'guest-device',
      consentAt: 2000,
      isHost: false,
      approved: true,
      connected: true,
    ));
    const chunk = LocalChunk(
      sessionId: 'session-1',
      participantId: 'guest-1',
      sequence: 0,
      path: '/private/session-1/guest-1/000000.pcm',
      startOffsetMicros: 10,
      sha256: 'valid-hash',
      sizeBytes: 8,
      acknowledged: false,
    );
    await store.recordChunk(chunk);
    await store.saveUploadCredentials(
      'session-1',
      'guest-1',
      token: 'local-token',
      roomInvitation: 'ws://192.168.1.2:4567/room?code=ABC123',
    );
    expect(await store.mayUploadAudio('session-1', 'guest-1', 'local-token'), isFalse);
    expect(await store.mayArmCapture('session-1', 'guest-1'), isTrue);
    expect(await store.mayRecordAudio('session-1', 'guest-1', 'local-token'), isFalse);
    await store.setSessionState('session-1', 'recording');
    await store.upsertSession(const LocalSession(
      id: 'session-1',
      hostName: 'Host',
      roomCode: 'ABC123',
      state: 'lobby',
      createdAt: 2000,
    ));
    expect(await store.pendingUploadTargets(), hasLength(1));
    expect(await store.mayUploadAudio('session-1', 'guest-1', 'local-token'), isTrue);
    expect(await store.mayRecordAudio('session-1', 'guest-1', 'local-token'), isTrue);
    expect(await store.mayUploadAudio('session-1', 'guest-1', 'wrong-token'), isFalse);
    await store.setSessionState('session-1', 'uploading');
    expect(await store.mayRecordAudio('session-1', 'guest-1', 'local-token'), isFalse);
    expect(await store.mayUploadAudio('session-1', 'guest-1', 'local-token'), isTrue);

    expect((await store.sessions()).single.id, 'session-1');
    expect((await store.pendingChunks('session-1', 'guest-1')).single.sequence, 0);

    await store.acknowledgeChunk('session-1', 'guest-1', 0);
    expect(await store.pendingChunks('session-1', 'guest-1'), isEmpty);

    await store.upsertParticipant(const LocalParticipant(
      id: 'guest-1',
      sessionId: 'session-1',
      name: 'Guest',
      deviceId: 'guest-device',
      consentAt: 2000,
      isHost: false,
      approved: true,
      connected: false,
    ));
    expect(await store.pendingChunks('session-1', 'guest-1'), isEmpty);
    expect((await store.allChunks('session-1', 'guest-1')).single.acknowledged, isTrue);

    await store.deleteSession('session-1');
    expect(await store.sessions(), isEmpty);
  });

  test('a sequence cannot be reused for different audio', () async {
    final store = await LocalStore.open(inMemoryDatabasePath);
    addTearDown(store.close);
    await store.createSession(const LocalSession(
      id: 'session-2',
      hostName: 'Host',
      roomCode: 'DEF456',
      state: 'recording',
      createdAt: 3000,
    ));
    await store.upsertParticipant(const LocalParticipant(
      id: 'guest',
      sessionId: 'session-2',
      name: 'Guest',
      deviceId: 'device',
      consentAt: 3000,
      isHost: false,
      approved: true,
      connected: true,
    ));
    const original = LocalChunk(
      sessionId: 'session-2',
      participantId: 'guest',
      sequence: 0,
      path: '/chunk.pcm',
      startOffsetMicros: 0,
      sha256: 'a',
      sizeBytes: 4,
      acknowledged: false,
    );
    await store.recordChunk(original);
    await expectLater(
      store.recordChunk(const LocalChunk(
        sessionId: 'session-2',
        participantId: 'guest',
        sequence: 0,
        path: '/different.pcm',
        startOffsetMicros: 0,
        sha256: 'b',
        sizeBytes: 4,
        acknowledged: false,
      )),
      throwsStateError,
    );
  });

  test('concurrent store handles share the database until the last close', () async {
    final first = await LocalStore.open(inMemoryDatabasePath);
    final second = await LocalStore.open(inMemoryDatabasePath);
    await first.createSession(const LocalSession(
      id: 'shared-session',
      hostName: 'Host',
      roomCode: 'SHARED',
      state: 'lobby',
      createdAt: 1,
    ));

    await first.close();
    expect((await second.sessions()).single.id, 'shared-session');
    await second.close();
  });
}
