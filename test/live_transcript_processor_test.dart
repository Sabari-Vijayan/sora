import 'dart:io';
import 'dart:typed_data';

import 'package:conversation_capture/src/asr_engine.dart';
import 'package:conversation_capture/src/live_transcript_processor.dart';
import 'package:conversation_capture/src/local_store.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show databaseFactoryFfi, sqfliteFfiInit;
import 'package:sqflite/sqflite.dart' show databaseFactory;

class _LiveFakeEngine implements AsrEngine {
  int calls = 0;

  @override
  String get engineId => 'fake-live-v1';

  @override
  Future<AsrResult> transcribe(
    Float32List monoPcm, {
    required int sampleRate,
  }) async {
    calls++;
    return AsrResult(
      text: 'live words $calls',
      tokens: const ['live', 'words'],
      timestamps: const [0.1],
      endTimestamps: const [0.6],
    );
  }

  @override
  Future<void> close() async {}
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('transcribes a durable chunk while the session is recording', () async {
    final temp = await Directory.systemTemp.createTemp('capture-live-asr-');
    final store = await LocalStore.open('${temp.path}/live.db');
    final engine = _LiveFakeEngine();
    final processor = LiveTranscriptProcessor(
      store: store,
      engine: engine,
      pollInterval: const Duration(hours: 1),
    );
    addTearDown(() async {
      await processor.close();
      await store.close();
      await temp.delete(recursive: true);
    });

    await store.createSession(
      const LocalSession(
        id: 'live-session',
        hostName: 'Host',
        roomCode: 'Solo',
        state: 'lobby',
        createdAt: 1,
      ),
    );
    await store.upsertParticipant(
      const LocalParticipant(
        id: 'host',
        sessionId: 'live-session',
        name: 'Host',
        deviceId: 'device',
        consentAt: 1,
        isHost: true,
        approved: true,
        connected: true,
      ),
    );
    await store.setSessionState('live-session', 'recording');
    final startedAt = (await store.sessionStartedAtMillis('live-session'))!;
    final bytes = Uint8List.fromList([0, 0, 1, 0, 2, 0, 3, 0]);
    final file = File('${temp.path}/chunk.pcm');
    await file.writeAsBytes(bytes, flush: true);
    await store.recordChunk(
      LocalChunk(
        sessionId: 'live-session',
        participantId: 'host',
        sequence: 0,
        path: file.path,
        startOffsetMicros: startedAt * 1000,
        sha256: sha256.convert(bytes).toString(),
        sizeBytes: bytes.length,
        acknowledged: false,
      ),
    );

    final updates = <List<TranscriptSegment>>[];
    final subscription = processor.updates.listen(updates.add);
    addTearDown(subscription.cancel);

    await processor.start('live-session');
    await Future<void>.delayed(Duration.zero);

    expect(engine.calls, 1);
    expect(updates, isNotEmpty);
    final segments = await store.transcriptSegments('live-session');
    expect(segments, hasLength(1));
    expect(segments.single.text, 'live words 1');
    expect(segments.single.startMs, 100);
    expect(segments.single.endMs, 600);
  });
}
