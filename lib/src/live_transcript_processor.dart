import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'asr_engine.dart';
import 'local_store.dart';

/// Produces provisional transcript rows while a recording is still active.
///
/// Audio capture remains the source of truth. The recorder publishes only
/// durable chunks, so this processor never reads a file while it is being
/// written. The final processor uses its own engine id and recomputes these
/// rows with multi-track attribution after the room stops.
class LiveTranscriptProcessor {
  LiveTranscriptProcessor({
    required LocalStore store,
    required AsrEngine engine,
    this.sampleRate = 16000,
    Duration pollInterval = const Duration(milliseconds: 500),
  }) : _store = store,
       _engine = engine,
       _pollInterval = pollInterval,
       _liveEngineId = '${engine.engineId}:live';

  final LocalStore _store;
  final AsrEngine _engine;
  final int sampleRate;
  final Duration _pollInterval;
  final String _liveEngineId;
  final _updates = StreamController<List<TranscriptSegment>>.broadcast();
  Timer? _timer;
  Future<void> _pumpChain = Future<void>.value();
  String? _sessionId;
  bool _closed = false;
  bool _running = false;

  Stream<List<TranscriptSegment>> get updates => _updates.stream;
  String get engineId => _liveEngineId;

  Future<void> start(String sessionId) async {
    if (_closed) throw StateError('Live transcript processor is closed.');
    if (_running)
      throw StateError('Live transcript processor is already running.');
    _sessionId = sessionId;
    _running = true;
    _timer = Timer.periodic(_pollInterval, (_) => _queuePump());
    await pump();
  }

  Future<void> pump() async {
    if (!_running || _closed || _sessionId == null) return;
    _queuePump();
    await _pumpChain;
  }

  void _queuePump() {
    if (!_running || _closed || _sessionId == null) return;
    _pumpChain = _pumpChain.then((_) => _processAvailable());
  }

  Future<void> _processAvailable() async {
    final sessionId = _sessionId;
    if (!_running || _closed || sessionId == null) return;
    final startedAt = await _store.sessionStartedAtMillis(sessionId);
    if (startedAt == null) return;

    final chunks = await _store.unprocessedChunks(sessionId, _liveEngineId);
    for (final chunk in chunks) {
      if (!_running || _closed) return;
      try {
        await _processChunk(chunk, startedAt);
        final segments = await _store.transcriptSegments(sessionId);
        if (!_updates.isClosed) _updates.add(segments);
      } catch (error, stack) {
        await _store.failChunkTranscription(
          chunk: chunk,
          engineId: _liveEngineId,
          error: error.toString(),
        );
        if (!_updates.isClosed) _updates.addError(error, stack);
      }
    }
  }

  Future<void> _processChunk(LocalChunk chunk, int startedAtMillis) async {
    final bytes = await File(chunk.path).readAsBytes();
    if (bytes.length != chunk.sizeBytes ||
        sha256.convert(bytes).toString() != chunk.sha256.toLowerCase()) {
      throw const FormatException('audio chunk failed its stored checksum');
    }
    await _store.markChunkProcessing(chunk, _liveEngineId);
    final result = await _engine.transcribe(
      pcm16ToFloat32(bytes),
      sampleRate: sampleRate,
    );
    final text = result.text.trim();
    final segments = <TranscriptSegment>[];
    if (text.isNotEmpty) {
      final starts = result.timestamps
          .where((value) => value.isFinite && value >= 0)
          .toList(growable: false);
      final ends = result.endTimestamps
          .where((value) => value.isFinite && value >= 0)
          .toList(growable: false);
      final chunkStartMs =
          (chunk.startOffsetMicros - startedAtMillis * 1000) ~/ 1000;
      final firstMs = starts.isEmpty ? 0 : (starts.first * 1000).round();
      final lastMs = starts.isEmpty
          ? pcm16ToFloat32(bytes).length * 1000 ~/ sampleRate
          : ends.isNotEmpty
          ? (ends.last * 1000).round()
          : (starts.last * 1000).round() + 1;
      final startMs = (chunkStartMs + firstMs).clamp(0, 1 << 31);
      final endMs = (chunkStartMs + lastMs).clamp(startMs + 1, 1 << 31);
      segments.add(
        TranscriptSegment(
          sessionId: chunk.sessionId,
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
      engineId: _liveEngineId,
      segments: segments,
    );
  }

  Future<void> stop({bool drain = true}) async {
    _timer?.cancel();
    _timer = null;
    if (drain) {
      await _pumpChain;
      await _processAvailable();
    }
    _running = false;
  }

  Future<void> close() async {
    if (_closed) return;
    await stop();
    _closed = true;
    await _updates.close();
    await _engine.close();
  }
}
