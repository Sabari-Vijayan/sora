import 'package:conversation_capture/src/time_alignment.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('uses lowest round-trip ping to estimate host offset', () {
    final samples = [
      const ClockPing(
        guestSentMicros: 1_000,
        hostReceivedMicros: 1_110,
        hostSentMicros: 1_120,
        guestReceivedMicros: 1_100,
      ),
      const ClockPing(
        guestSentMicros: 2_000,
        hostReceivedMicros: 2_010,
        hostSentMicros: 2_020,
        guestReceivedMicros: 2_030,
      ),
    ];

    expect(estimateHostOffset(samples), 0);
    expect(guestSampleToHostMicros(50, 250), 300);
  });

  test('rejects an empty sample list', () {
    expect(() => estimateHostOffset([]), throwsArgumentError);
  });

  test('refines a guest envelope shifted two frames late', () {
    const levels = <double>[
      0.01, 0.08, 0.02, 0.12, 0.03, 0.09, 0.015, 0.11, 0.04, 0.07,
      0.025, 0.13, 0.01, 0.1, 0.035, 0.06, 0.02, 0.14, 0.03, 0.08,
    ];
    final reference = {for (var i = 0; i < levels.length; i++) i: levels[i]};
    final lateCandidate = {
      for (var i = 0; i < levels.length; i++) i + 2: levels[i],
    };
    expect(estimateEnvelopeOffsetFrames(reference, lateCandidate), -2);
  });

  test('ignores constant envelopes without a usable correlation', () {
    expect(
      estimateEnvelopeOffsetFrames(
        {for (var i = 0; i < 12; i++) i: 0.1},
        {for (var i = 0; i < 12; i++) i: 0.1},
      ),
      0,
    );
  });
}
