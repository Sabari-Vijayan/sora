import 'dart:io';
import 'dart:typed_data';

import 'package:conversation_capture/src/asr_engine.dart';
import 'package:conversation_capture/src/local_store.dart';
import 'package:conversation_capture/src/room_server.dart';
import 'package:conversation_capture/src/transcript_processor.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart' show databaseFactory;
import 'package:sqflite_common_ffi/sqflite_ffi.dart'
    show databaseFactoryFfi, sqfliteFfiInit;

class _SoloEngine implements AsrEngine {
  Float32List? received;
  @override
  String get engineId => 'solo-test';
  @override
  Future<AsrResult> transcribe(
    Float32List monoPcm, {
    required int sampleRate,
  }) async {
    expect(sampleRate, 16000);
    received = monoPcm;
    return const AsrResult(
      text: 'My podcast',
      tokens: ['My', 'podcast'],
      timestamps: [0, 0.1],
      endTimestamps: [0.1, 0.2],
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

  test(
    'solo session needs consent and start, records offline, and transcribes intact audio',
    () async {
      final temp = await Directory.systemTemp.createTemp('solo-recording-');
      final store = await LocalStore.open('${temp.path}/sessions.db');
      RoomServer? room;
      final engine = _SoloEngine();
      final processor = TranscriptProcessor(store: store, engine: engine);
      addTearDown(() async {
        await processor.close();
        await room?.close();
        await store.close();
        await temp.delete(recursive: true);
      });

      Future<RoomServer> create(int consent) => RoomServer.create(
        hostName: 'Ada',
        hostConsentAt: consent,
        bindAddress: InternetAddress.loopbackIPv4,
        storageDirectory: temp,
        localStore: store,
        solo: true,
      );
      await expectLater(create(0), throwsArgumentError);
      final session = await create(1);
      room = session;
      expect(session.isSolo, isTrue);
      expect(session.port, 0);
      expect(session.discovery, isNull);
      expect(session.participants, hasLength(1));
      expect(await store.mayArmCapture(session.sessionId, 'host'), isTrue);
      expect(
        await store.mayRecordAudio(
          session.sessionId,
          'host',
          'host-local-capture',
        ),
        isFalse,
      );
      await expectLater(session.stop(), throwsStateError);
      await session.start();
      expect(
        await store.mayRecordAudio(
          session.sessionId,
          'host',
          'host-local-capture',
        ),
        isTrue,
      );
      await expectLater(
        processor.processSession(session.sessionId),
        throwsStateError,
      );

      // Constant quiet speech would otherwise be treated as the noise floor.
      final bytes = Uint8List.fromList(
        List.generate(6400, (i) => i.isEven ? 128 : 0),
      );
      final file = File('${session.storageDirectory.path}/solo.pcm');
      await file.writeAsBytes(bytes);
      final started = (await store.sessionStartedAtMillis(session.sessionId))!;
      await store.recordChunk(
        LocalChunk(
          sessionId: session.sessionId,
          participantId: 'host',
          sequence: 0,
          path: file.path,
          startOffsetMicros: started * 1000,
          sha256: sha256.convert(bytes).toString(),
          sizeBytes: bytes.length,
          acknowledged: true,
        ),
      );
      await session.stop();
      expect(
        await store.mayRecordAudio(
          session.sessionId,
          'host',
          'host-local-capture',
        ),
        isFalse,
      );
      await processor.processSession(session.sessionId);
      expect(engine.received, orderedEquals(pcm16ToFloat32(bytes)));
      final transcript = await store.transcriptSegments(session.sessionId);
      expect(transcript.single.text, 'My podcast');
      expect(transcript.single.participantId, 'host');
      expect(transcript.single.startMs, 0);
      expect(transcript.single.endMs, 200);
      expect((await store.sessions()).single.state, 'done');
      expect((await store.sessions()).single.roomCode, 'Solo');
    },
  );
}
