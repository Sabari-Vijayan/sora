import 'package:conversation_capture/src/bleed_removal.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps dominant mic and suppresses quiet bleed', () {
    final owners = dominantSpeakers([
      const AudioFrame(participantId: 'near', rms: 1, noiseFloor: 0.1),
      const AudioFrame(participantId: 'far', rms: 0.12, noiseFloor: 0.1),
    ]);

    expect(owners, {'near'});
  });

  test('keeps two clearly overlapping speakers', () {
    final owners = dominantSpeakers([
      const AudioFrame(participantId: 'one', rms: 1, noiseFloor: 0.1),
      const AudioFrame(participantId: 'two', rms: 0.95, noiseFloor: 0.1),
    ]);

    expect(owners, {'one', 'two'});
  });

  test('silence yields no speaker', () {
    expect(
      dominantSpeakers([
        const AudioFrame(participantId: 'silence', rms: 0.1, noiseFloor: 0.1),
      ]),
      isEmpty,
    );
  });
}
