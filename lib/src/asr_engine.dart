import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart';

class AsrResult {
  const AsrResult({
    required this.text,
    required this.tokens,
    required this.timestamps,
  });

  final String text;
  final List<String> tokens;
  final List<double> timestamps;
}

/// Speech-recognition boundary. Implementations must perform local inference
/// and must not make network requests.
abstract interface class AsrEngine {
  String get engineId;

  Future<AsrResult> transcribe(Float32List monoPcm, {required int sampleRate});

  Future<void> close();
}

/// sherpa_onnx non-streaming engine. Pass the selected English model config;
/// model choice remains explicit rather than silently choosing a Phase 0 winner.
class SherpaOnnxOfflineAsrEngine implements AsrEngine {
  SherpaOnnxOfflineAsrEngine._(this.engineId, this._recognizer);

  final OfflineRecognizer _recognizer;
  @override
  final String engineId;
  bool _closed = false;

  static Future<SherpaOnnxOfflineAsrEngine> create({
    required String engineId,
    required OfflineRecognizerConfig config,
  }) async {
    if (engineId.trim().isEmpty) {
      throw ArgumentError.value(engineId, 'engineId');
    }
    final recognizer = await OfflineRecognizer.createAsync(config);
    return SherpaOnnxOfflineAsrEngine._(engineId, recognizer);
  }

  @override
  Future<AsrResult> transcribe(
    Float32List monoPcm, {
    required int sampleRate,
  }) async {
    if (_closed) throw StateError('ASR engine has been closed.');
    if (sampleRate <= 0 || monoPcm.isEmpty) {
      throw ArgumentError('PCM must be non-empty and have a positive sample rate.');
    }
    final stream = _recognizer.createStream();
    try {
      stream.acceptWaveform(samples: monoPcm, sampleRate: sampleRate);
      _recognizer.decode(stream);
      final result = _recognizer.getResult(stream);
      return AsrResult(
        text: result.text.trim(),
        tokens: List.unmodifiable(result.tokens),
        timestamps: List.unmodifiable(result.timestamps),
      );
    } finally {
      stream.free();
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _recognizer.free();
  }
}

/// Converts little-endian signed PCM16 bytes to sherpa's normalized floats.
Float32List pcm16ToFloat32(Uint8List bytes) {
  if (bytes.isEmpty || bytes.length.isOdd) {
    throw ArgumentError.value(bytes.length, 'bytes.length', 'must be non-empty PCM16');
  }
  final data = ByteData.sublistView(bytes);
  final samples = Float32List(bytes.length ~/ 2);
  for (var i = 0; i < samples.length; i++) {
    samples[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
  }
  return samples;
}
