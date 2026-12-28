import 'dart:typed_data';

import 'package:conversation_capture/src/audio_attribution.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('dominant nearby microphone owns a frame; close overlap keeps both', () {
    final owners = assignSpeakerFrames({
      0: {'near': 0.001, 'bleed': 0.001},
      1: {'near': 0.2, 'bleed': 0.01},
      2: {'near': 0.2, 'bleed': 0.19},
    });
    expect(owners[1], {'near'});
    expect(owners[2], {'near', 'bleed'});
  });

  test('non-owner frames are zeroed while owner frames remain unchanged', () {
    final samples = Float32List(3200)..fillRange(0, 3200, 0.5);
    final filtered = suppressNonOwnerFrames(
      samples: samples,
      chunkStartMicros: 0,
      participantId: 'bleed',
      owners: const {
        1: {'speaker'},
        2: {'bleed'},
      },
    );
    expect(filtered.take(1600).every((sample) => sample == 0), isTrue);
    expect(filtered.skip(1600).every((sample) => sample == 0.5), isTrue);
  });

  test('silence has no attributed speaker', () {
    expect(assignSpeakerFrames({1: {'quiet': 0}})[1], isEmpty);
  });

  test('speaker attribution applies envelope alignment before ownership', () {
    const levels = <double>[
      0.01, 0.08, 0.02, 0.12, 0.03, 0.09, 0.015, 0.11, 0.04, 0.07,
      0.025, 0.13, 0.01, 0.1, 0.035, 0.06, 0.02, 0.14, 0.03, 0.08,
    ];
    final frames = <int, Map<String, double>>{};
    for (var i = 0; i < levels.length; i++) {
      frames.putIfAbsent(i, () => {})['host'] = levels[i];
      frames.putIfAbsent(i + 2, () => {})['guest'] = levels[i];
    }
    final aligned = refineSpeakerFrameAttribution(frames);
    expect(aligned.offsetFrames['guest'], -2);
  });
}
