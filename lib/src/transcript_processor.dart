import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'audio_attribution.dart';
import 'asr_engine.dart';
import 'local_store.dart';

class TranscriptProcessingProgress {
  const TranscriptProcessingProgress({
    required this.sessionId,
    required this.completedChunks,
    required this.totalChunks,
  });

  final String sessionId;
  final int completedChunks;
  final int totalChunks;

  double get fraction => totalChunks == 0 ? 1 : completedChunks / totalChunks;
}

/// Resumable offline transcript job. Each durable audio chunk is committed as
/// a unit: transcript rows and the processed marker share one SQLite transaction.
class TranscriptProcessor {
  TranscriptProcessor({
    required LocalStore store,
    required AsrEngine engine,
    this.sampleRate = 16000,
  }) : _store = store,
       _engine = engine;

  final LocalStore _store;
  final AsrEngine _engine;
  final int sampleRate;
  final _progress = StreamController<TranscriptProcessingProgress>.broadcast();
  final _processingSessions = <String>{};
  bool _closed = false;

  String get engineId => _engine.engineId;
  Stream<TranscriptProcessingProgress> get progress => _progress.stream;

  Future<void> processSession(String sessionId) async {
    if (_closed) throw StateError('Transcript processor is closed.');
    if (_processingSessions.isNotEmpty) {
      throw StateError(
        'Another transcript session is already being processed.',
      );
    }
    if (!_processingSessions.add(sessionId)) {
      throw StateError('This session is already being processed.');
    }
    try {
      final state = await _store.sessionState(sessionId);
      if (state != 'uploading' && state != 'processing' && state != 'done') {
        throw StateError('Stop the recording before transcript processing.');
      }
      final startedAtMillis = await _store.sessionStartedAtMillis(sessionId);
      if (startedAtMillis == null) {
        throw StateError('Session has not recorded a start time.');
      }
      final chunks = await _store.chunksForSession(sessionId);
      if (chunks.isEmpty)
        throw StateError('Session has no audio chunks to transcribe.');
      final singleSpeaker =
          chunks.map((chunk) => chunk.participantId).toSet().length == 1;
      // A single microphone has no competing speaker tracks to suppress.
      final attribution = singleSpeaker
          ? const SpeakerFrameAttribution(owners: {}, offsetFrames: {})
          : await _assignOwners(chunks);

      var completed = await _store.processedChunkCount(sessionId, engineId);
      await _store.setProcessingProgress(
        sessionId,
        completed / chunks.length,
        state: 'processing',
      );
      _emit(sessionId, completed, chunks.length);

      for (final chunk in chunks) {
        if (await _store.isChunkProcessed(
          sessionId,
          chunk.participantId,
          chunk.sequence,
          engineId,
        )) {
          continue;
        }

        await _store.markChunkProcessing(chunk, engineId);
        try {
          final bytes = await File(chunk.path).readAsBytes();
          if (bytes.length != chunk.sizeBytes ||
              sha256.convert(bytes).toString() != chunk.sha256.toLowerCase()) {
            throw const FormatException(
              'audio chunk failed its stored checksum',
            );
          }
          final samples = singleSpeaker
              ? pcm16ToFloat32(bytes)
              : suppressNonOwnerFrames(
                  samples: pcm16ToFloat32(bytes),
                  chunkStartMicros:
                      chunk.startOffsetMicros +
                      attribution.offsetMicros(chunk.participantId),
                  participantId: chunk.participantId,
                  owners: attribution.owners,
                );
          final result = await _engine.transcribe(
            samples,
            sampleRate: sampleRate,
          );
          final segments = <TranscriptSegment>[];
          final text = result.text.trim();
          if (text.isNotEmpty) {
            final validTimestamps = result.timestamps
                .where((value) => value.isFinite && value >= 0)
                .toList(growable: false);
            final alignedChunkStartMicros =
                chunk.startOffsetMicros +
                attribution.offsetMicros(chunk.participantId);
            final chunkRelativeStartMs =
                (alignedChunkStartMicros - startedAtMillis * 1000) ~/ 1000;
            final firstTokenMs = validTimestamps.isEmpty
                ? 0
                : (validTimestamps.first * 1000).round();
            final validEndTimestamps = result.endTimestamps
                .where((value) => value.isFinite && value >= 0)
                .toList(growable: false);
            final lastTokenMs = validTimestamps.isEmpty
                ? samples.length * 1000 ~/ sampleRate
                : validEndTimestamps.isNotEmpty
                ? (validEndTimestamps.last * 1000).round()
                : (validTimestamps.last * 1000).round() + 1;
            final relativeStartMs = chunkRelativeStartMs + firstTokenMs;
            final startMs = relativeStartMs < 0 ? 0 : relativeStartMs;
            final calculatedEndMs = chunkRelativeStartMs + lastTokenMs;
            final endMs = calculatedEndMs <= startMs
                ? startMs + 1
                : calculatedEndMs;
            segments.add(
              TranscriptSegment(
                sessionId: sessionId,
                participantId: chunk.participantId,
                sourceSequence: chunk.sequence,
                segmentIndex: 0,
                startMs: startMs,
                endMs: endMs,
                text: text,
              ),
            );
          }
          await _store.completeChunkTranscription(
            chunk: chunk,
            engineId: engineId,
            segments: segments,
          );
        } on Object catch (error) {
          await _store.failChunkTranscription(
            chunk: chunk,
            engineId: engineId,
            error: error.toString(),
          );
          rethrow;
        }

        completed = await _store.processedChunkCount(sessionId, engineId);
        await _store.setProcessingProgress(
          sessionId,
          completed / chunks.length,
          state: 'processing',
        );
        _emit(sessionId, completed, chunks.length);
        // Let Flutter paint progress between synchronous native ASR calls.
        await Future<void>.delayed(Duration.zero);
      }

      await _store.setProcessingProgress(sessionId, 1, state: 'done');
      _emit(sessionId, chunks.length, chunks.length);
    } finally {
      _processingSessions.remove(sessionId);
    }
  }

  Future<SpeakerFrameAttribution> _assignOwners(List<LocalChunk> chunks) async {
    final levels = <int, Map<String, double>>{};
    for (final chunk in chunks) {
      final bytes = await File(chunk.path).readAsBytes();
      if (bytes.length != chunk.sizeBytes ||
          sha256.convert(bytes).toString() != chunk.sha256.toLowerCase()) {
        throw const FormatException('audio chunk failed its stored checksum');
      }
      final envelope = pcmFrameRms(
        pcm16ToFloat32(bytes),
        chunk.startOffsetMicros,
      );
      for (final entry in envelope.entries) {
        final frame = levels.putIfAbsent(entry.key, () => <String, double>{});
        final previous = frame[chunk.participantId];
        if (previous == null || entry.value > previous) {
          frame[chunk.participantId] = entry.value;
        }
      }
    }
    return refineSpeakerFrameAttribution(levels);
  }

  void _emit(String sessionId, int completed, int total) {
    _progress.add(
      TranscriptProcessingProgress(
        sessionId: sessionId,
        completedChunks: completed,
        totalChunks: total,
      ),
    );
  }

  Future<void> close() async {
    if (_closed) return;
    if (_processingSessions.isNotEmpty) {
      throw StateError(
        'Wait for transcript processing to finish before closing.',
      );
    }
    _closed = true;
    await _progress.close();
    await _engine.close();
  }
}
