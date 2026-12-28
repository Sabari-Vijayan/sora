/// A 100 ms audio energy observation from one participant's microphone.
class AudioFrame {
  const AudioFrame({
    required this.participantId,
    required this.rms,
    required this.noiseFloor,
    this.speaking = true,
  });

  final String participantId;
  final double rms;
  final double noiseFloor;
  final bool speaking;

  double get relativeLevel => rms <= 0 || noiseFloor <= 0
      ? 0
      : 20 * _log10(rms / noiseFloor);
}

/// Attributes a frame to the loudest nearby mic above its ambient noise.
///
/// Two speakers are retained only when their corrected levels are within the
/// configured overlap margin. Empty input and silence produce no owners.
Set<String> dominantSpeakers(
  Iterable<AudioFrame> frames, {
  double minimumAboveNoiseDb = 6,
  double overlapMarginDb = 3,
}) {
  final active = frames
      .where((frame) => frame.speaking && frame.relativeLevel >= minimumAboveNoiseDb)
      .toList()
    ..sort((a, b) => b.relativeLevel.compareTo(a.relativeLevel));
  if (active.isEmpty) return const {};

  final owners = <String>{active.first.participantId};
  if (active.length > 1 &&
      active.first.relativeLevel - active[1].relativeLevel <= overlapMarginDb) {
    owners.add(active[1].participantId);
  }
  return owners;
}

double _log10(double value) => _ln(value) / 2.302585092994046;

// Dart's core math implementation is intentionally avoided here so this
// numerical policy remains easy to port to the experiment harness.
double _ln(double x) {
  // Range reduction plus the atanh series; enough precision for relative dB.
  var exponent = 0;
  while (x >= 2) {
    x /= 2;
    exponent++;
  }
  while (x < 1) {
    x *= 2;
    exponent--;
  }
  final z = (x - 1) / (x + 1);
  final z2 = z * z;
  var term = z;
  var sum = 0.0;
  for (var denominator = 1; denominator <= 39; denominator += 2) {
    sum += term / denominator;
    term *= z2;
  }
  return 2 * sum + exponent * 0.6931471805599453;
}
