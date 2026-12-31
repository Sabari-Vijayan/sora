import 'dart:typed_data';

class AsrResult {
  const AsrResult({
    required this.text,
    required this.tokens,
    required this.timestamps,
    this.endTimestamps = const [],
  });

  final String text;
  final List<String> tokens;
  final List<double> timestamps;
  final List<double> endTimestamps;
}

/// Speech-recognition boundary. Implementations must perform local inference
/// and must not make network requests.
abstract interface class AsrEngine {
  String get engineId;

  Future<AsrResult> transcribe(Float32List monoPcm, {required int sampleRate});

  Future<void> close();
}

/// Converts little-endian signed PCM16 bytes to normalized mono float samples.
Float32List pcm16ToFloat32(Uint8List bytes) {
  if (bytes.isEmpty || bytes.length.isOdd) {
    throw ArgumentError.value(
      bytes.length,
      'bytes.length',
      'must be non-empty PCM16',
    );
  }
  final data = ByteData.sublistView(bytes);
  final samples = Float32List(bytes.length ~/ 2);
  for (var i = 0; i < samples.length; i++) {
    samples[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
  }
  return samples;
}
