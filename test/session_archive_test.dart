import 'dart:io';

import 'package:conversation_capture/src/local_store.dart';
import 'package:conversation_capture/src/session_archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart' show databaseFactory;
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show databaseFactoryFfi, sqfliteFfiInit;

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('deletes a session folder and cascades its metadata', () async {
    final temp = await Directory.systemTemp.createTemp('capture-archive-');
    final store = await LocalStore.open('${temp.path}/sessions.db');
    addTearDown(() async {
      await store.close();
      await temp.delete(recursive: true);
    });
    await store.createSession(const LocalSession(
      id: 'session-archive',
      hostName: 'Host',
      roomCode: 'ARCHIVE',
      state: 'done',
      createdAt: 1,
    ));
    await store.upsertParticipant(const LocalParticipant(
      id: 'host',
      sessionId: 'session-archive',
      name: 'Host',
      deviceId: 'host',
      consentAt: 1,
      isHost: true,
      approved: true,
      connected: false,
    ));
    final sessionDirectory = Directory('${temp.path}/audio/session-archive');
    await sessionDirectory.create(recursive: true);
    final audio = File('${sessionDirectory.path}/chunk.pcm');
    await audio.writeAsBytes([1, 2, 3, 4]);

    await SessionArchive(
      store: store,
      sessionsDirectory: Directory('${temp.path}/audio'),
    ).delete('session-archive');

    expect(await sessionDirectory.exists(), isFalse);
    expect(await store.sessions(), isEmpty);
    expect(await store.participants('session-archive'), isEmpty);
  });

  test('rejects IDs that could escape the sessions directory', () async {
    final temp = await Directory.systemTemp.createTemp('capture-archive-');
    final store = await LocalStore.open('${temp.path}/sessions.db');
    addTearDown(() async {
      await store.close();
      await temp.delete(recursive: true);
    });

    await expectLater(
      SessionArchive(store: store, sessionsDirectory: temp).delete('../outside'),
      throwsArgumentError,
    );
  });
}
