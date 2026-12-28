import 'dart:io';
import 'dart:typed_data';

import 'package:conversation_capture/src/asr_engine.dart';
import 'package:conversation_capture/src/local_store.dart';
import 'package:conversation_capture/src/transcript_processor.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart' show databaseFactory;
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show databaseFactoryFfi, sqfliteFfiInit;

class _FailOnceAsrEngine implements AsrEngine {
  int calls = 0;

  @override
  String get engineId => 'fake-english-v1';

  @override
  Future<AsrResult> transcribe(Float32List monoPcm, {required int sampleRate}) async {
    calls++;
    if (calls == 2) throw StateError('temporary model failure');
    return AsrResult(
      text: 'spoken phrase $calls',
      tokens: const [],
      timestamps: const [0.25, 0.8],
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

  test('resumes failed chunk without repeating committed chunks', () async {
    final temp = await Directory.systemTemp.createTemp('capture-asr-');
    final store = await LocalStore.open('${temp.path}/transcript.db');
    final engine = _FailOnceAsrEngine();
    final processor = TranscriptProcessor(store: store, engine: engine);
    final progress = <double>[];
    final progressSubscription = processor.progress.listen(
      (event) => progress.add(event.fraction),
    );
    addTearDown(() async {
      await progressSubscription.cancel();
      await processor.close();
      await store.close();
      await temp.delete(recursive: true);
    });

    await store.createSession(const LocalSession(
      id: 'asr-session',
      hostName: 'Host',
      roomCode: 'ASR123',
      state: 'lobby',
      createdAt: 1,
    ));
    await store.upsertParticipant(const LocalParticipant(
      id: 'speaker-a',
      sessionId: 'asr-session',
      name: 'Asha',
      deviceId: 'device-a',
      consentAt: 1,
      isHost: true,
      approved: true,
      connected: true,
    ));
    await store.setSessionState('asr-session', 'recording');
    final startedAt = (await store.sessionStartedAtMillis('asr-session'))!;

    for (var sequence = 0; sequence < 2; sequence++) {
      final file = File('${temp.path}/audio/$sequence.pcm');
      await file.parent.create(recursive: true);
      final bytes = [0, 0, 0, 0, 0, 0, 0, 0];
      await file.writeAsBytes(bytes, flush: true);
      await store.recordChunk(LocalChunk(
        sessionId: 'asr-session',
        participantId: 'speaker-a',
        sequence: sequence,
        path: file.path,
        startOffsetMicros: startedAt * 1000 + sequence * 1000000,
        sha256: sha256.convert(bytes).toString(),
        sizeBytes: bytes.length,
        acknowledged: true,
      ));
    }
    await store.setSessionState('asr-session', 'uploading');

    await expectLater(processor.processSession('asr-session'), throwsStateError);
    expect(engine.calls, 2);
    expect((await store.transcriptSegments('asr-session')), hasLength(1));
    expect((await store.sessions()).single.state, 'processing');

    await processor.processSession('asr-session');
    expect(engine.calls, 3); // The first chunk remained committed and is skipped.
    final segments = await store.transcriptSegments('asr-session');
    expect(segments, hasLength(2));
    expect(segments.first.text, 'spoken phrase 1');
    expect(segments.last.text, 'spoken phrase 3');
    expect(segments.first.participantId, 'speaker-a');
    expect(segments.first.startMs, 250);
    expect(segments.last.startMs, 1250);
    expect(segments.first.endMs, 801);
    expect((await store.sessions()).single.state, 'done');
    expect((await store.sessions()).single.processingProgress, 1);
    await Future<void>.delayed(Duration.zero);
    expect(progress, contains(0.5));
    expect(progress.last, 1);

    await store.updateTranscriptText(segments.first.id!, 'corrected words');
    await store.updateParticipantName('asr-session', 'speaker-a', 'Asha Rao');
    expect((await store.transcriptSegments('asr-session')).first.text, 'corrected words');
    expect((await store.participants('asr-session')).single.name, 'Asha Rao');
  });

  test('refuses to process a session before it has stopped recording', () async {
    final temp = await Directory.systemTemp.createTemp('capture-asr-state-');
    final store = await LocalStore.open('${temp.path}/transcript.db');
    final processor = TranscriptProcessor(store: store, engine: _FailOnceAsrEngine());
    addTearDown(() async {
      await processor.close();
      await store.close();
      await temp.delete(recursive: true);
    });
    await store.createSession(const LocalSession(
      id: 'active-session',
      hostName: 'Host',
      roomCode: 'ACTIVE',
      state: 'recording',
      createdAt: 1,
    ));
    await expectLater(processor.processSession('active-session'), throwsStateError);
  });
}
