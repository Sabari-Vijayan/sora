import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'local_store.dart';

class AudioChunk {
  const AudioChunk({
    required this.sequence,
    required this.path,
    required this.startOffsetMicros,
    required this.sha256,
  });

  final int sequence;
  final String path;
  final int startOffsetMicros;
  final String sha256;
}

/// Captures mono PCM16 into durable 30-second files.
///
/// This object must only be started after the participant has consented and
/// the host's start message has been accepted. It refuses unsafe call order.
class AudioChunkRecorder {
  AudioChunkRecorder({AudioRecorder? recorder})
      : _recorder = recorder ?? AudioRecorder();

  static const sampleRate = 16000;
  static const chunkSeconds = 30;
  static const _bytesPerChunk = sampleRate * 2 * chunkSeconds;

  final AudioRecorder _recorder;
  final _chunks = StreamController<AudioChunk>.broadcast();
  StreamSubscription<List<int>>? _subscription;
  Directory? _directory;
  LocalStore? _store;
  late String _sessionId;
  late String _participantId;
  final List<int> _pending = [];
  Future<void> _writeChain = Future<void>.value();
  Object? _writeError;
  StackTrace? _writeStack;
  int _sequence = 0;
  int _chunkStartMicros = 0;
  bool _running = false;
  bool _closed = false;

  Stream<AudioChunk> get completedChunks => _chunks.stream;
  bool get isRecording => _running;

  Future<void> start({
    required bool participantConsented,
    required bool hostStarted,
    required int hostClockOffsetMicros,
    required String sessionId,
    required String participantId,
    required String uploadToken,
    required LocalStore store,
  }) async {
    if (!participantConsented || !hostStarted) {
      throw StateError('Consent and host start are required before microphone use.');
    }
    if (_running) throw StateError('Recorder is already running.');
    if (_closed) throw StateError('Recorder has been disposed.');
    if (!_safeId.hasMatch(sessionId) || !_safeId.hasMatch(participantId)) {
      throw ArgumentError('Session and participant IDs must be safe path components.');
    }
    if (!await store.mayRecordAudio(sessionId, participantId, uploadToken)) {
      throw StateError('Consent, host approval, or host start has not been recorded.');
    }
    if (!await _recorder.hasPermission()) {
      throw StateError('Microphone permission was not granted.');
    }

    final root = await getApplicationSupportDirectory();
    _directory = Directory(
      '${root.path}/sessions/$sessionId/$participantId',
    );
    _sessionId = sessionId;
    _participantId = participantId;
    _store = store;
    _writeError = null;
    _writeStack = null;
    await _directory!.create(recursive: true);
    final existingChunks = await store.allChunks(sessionId, participantId);
    _sequence = existingChunks.isEmpty ? 0 : existingChunks.last.sequence + 1;
    _chunkStartMicros = DateTime.now().microsecondsSinceEpoch +
        hostClockOffsetMicros;

    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: sampleRate,
        numChannels: 1,
        autoGain: false,
        echoCancel: false,
        noiseSuppress: false,
      ),
    );
    _running = true;
    _subscription = stream.listen(
      _onAudio,
      onError: (Object error, StackTrace stack) {
        _chunks.addError(error, stack);
      },
      onDone: () => _running = false,
      cancelOnError: false,
    );
  }

  void _onAudio(List<int> bytes) {
    var offset = 0;
    while (offset < bytes.length) {
      final needed = _bytesPerChunk - _pending.length;
      final remaining = bytes.length - offset;
      final count = remaining < needed ? remaining : needed;
      _pending.addAll(bytes.getRange(offset, offset + count));
      offset += count;
      if (_pending.length == _bytesPerChunk) {
        _queueChunk(_pending);
      }
    }
  }

  void _queueChunk(List<int> bytes) {
    final durableBytes = List<int>.of(bytes);
    _pending.clear();
    _writeChain = _writeChain.then((_) => _writeChunk(durableBytes)).catchError(
      (Object error, StackTrace stack) {
        _writeError ??= error;
        _writeStack ??= stack;
        _chunks.addError(error, stack);
      },
    );
  }

  Future<void> _writeChunk(List<int> durableBytes) async {
    final directory = _directory;
    if (directory == null) throw StateError('Chunk directory is not ready.');
    final sequence = _sequence++;
    final path = '${directory.path}/${sequence.toString().padLeft(6, '0')}.pcm';
    final file = File(path);
    await file.writeAsBytes(durableBytes, flush: true);
    await _store!.recordChunk(LocalChunk(
      sessionId: _sessionId,
      participantId: _participantId,
      sequence: sequence,
      path: path,
      startOffsetMicros: _chunkStartMicros,
      sha256: sha256.convert(durableBytes).toString(),
      sizeBytes: durableBytes.length,
      acknowledged: false,
    ));
    _chunks.add(AudioChunk(
      sequence: sequence,
      path: path,
      startOffsetMicros: _chunkStartMicros,
      sha256: sha256.convert(durableBytes).toString(),
    ));
    _chunkStartMicros += chunkSeconds * 1000000;
  }

  /// Flushes a final short chunk after stopping; no empty file is created.
  Future<void> stop() async {
    if (!_running && _subscription == null) return;
    await _recorder.stop();
    await _subscription?.cancel();
    _subscription = null;
    _running = false;
    if (_pending.isNotEmpty) {
      _queueChunk(_pending);
    }
    await _writeChain;
    final error = _writeError;
    if (error != null) Error.throwWithStackTrace(error, _writeStack!);
  }

  Future<void> dispose() async {
    if (_closed) return;
    try {
      await stop();
    } finally {
      _closed = true;
      await _recorder.dispose();
      await _chunks.close();
    }
  }

  static final _safeId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
}
