import 'dart:typed_data';

import 'package:conversation_capture/src/asr_engine.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('converts little-endian PCM16 to normalized floats', () {
    final result = pcm16ToFloat32(Uint8List.fromList([0, 128, 255, 127]));

    expect(result, hasLength(2));
    expect(result[0], -1.0);
    expect(result[1], closeTo(32767 / 32768, 0.000001));
  });

  test('rejects empty or odd-sized PCM16 buffers', () {
    expect(() => pcm16ToFloat32(Uint8List(0)), throwsArgumentError);
    expect(() => pcm16ToFloat32(Uint8List.fromList([0])), throwsArgumentError);
  });
}
