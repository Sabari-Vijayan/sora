import 'dart:math' as math;

/// One NTP-style clock sample: guest send, host receive/send, guest receive.
class ClockPing {
  const ClockPing({
    required this.guestSentMicros,
    required this.hostReceivedMicros,
    required this.hostSentMicros,
    required this.guestReceivedMicros,
  });

  final int guestSentMicros;
  final int hostReceivedMicros;
  final int hostSentMicros;
  final int guestReceivedMicros;

  int get roundTripMicros =>
      (guestReceivedMicros - guestSentMicros) -
      (hostSentMicros - hostReceivedMicros);

  /// Host clock minus guest clock.
  int get hostOffsetMicros =>
      ((hostReceivedMicros - guestSentMicros) +
              (hostSentMicros - guestReceivedMicros)) ~/
          2;
}

/// Selects the least-congested sample to minimize clock-offset error.
int estimateHostOffset(Iterable<ClockPing> samples) {
  if (samples.isEmpty) {
    throw ArgumentError.value(samples, 'samples', 'must not be empty');
  }
  final usable = samples.where((sample) => sample.roundTripMicros >= 0).toList();
  if (usable.isEmpty) {
    throw ArgumentError.value(samples, 'samples', 'no valid clock samples');
  }
  usable.sort((a, b) => a.roundTripMicros.compareTo(b.roundTripMicros));
  return usable.first.hostOffsetMicros;
}

/// Converts a guest-local sample timestamp into the host's monotonic timeline.
int guestSampleToHostMicros(int guestSampleMicros, int hostMinusGuestMicros) =>
    guestSampleMicros + hostMinusGuestMicros;

/// Refines an already synchronized guest track against the host track using
/// 100 ms RMS envelopes. Positive values mean shift the candidate later.
/// Weak/short correlations leave the ping-derived alignment unchanged.
int estimateEnvelopeOffsetFrames(
  Map<int, double> reference,
  Map<int, double> candidate, {
  int maximumLagFrames = 5,
  double minimumCorrelation = 0.25,
}) {
  if (maximumLagFrames < 0) {
    throw ArgumentError.value(maximumLagFrames, 'maximumLagFrames');
  }
  var bestLag = 0;
  var bestCorrelation = double.negativeInfinity;
  for (var lag = -maximumLagFrames; lag <= maximumLagFrames; lag++) {
    final pairs = <(double, double)>[];
    for (final entry in reference.entries) {
      final other = candidate[entry.key - lag];
      if (other != null) pairs.add((entry.value, other));
    }
    if (pairs.length < 8) continue;
    final meanA = pairs.fold<double>(0, (sum, pair) => sum + pair.$1) / pairs.length;
    final meanB = pairs.fold<double>(0, (sum, pair) => sum + pair.$2) / pairs.length;
    var covariance = 0.0;
    var squareA = 0.0;
    var squareB = 0.0;
    for (final pair in pairs) {
      final a = pair.$1 - meanA;
      final b = pair.$2 - meanB;
      covariance += a * b;
      squareA += a * a;
      squareB += b * b;
    }
    if (squareA == 0 || squareB == 0) continue;
    final correlation = covariance / math.sqrt(squareA * squareB);
    if (correlation > bestCorrelation ||
        (correlation == bestCorrelation && lag.abs() < bestLag.abs())) {
      bestCorrelation = correlation;
      bestLag = lag;
    }
  }
  return bestCorrelation >= minimumCorrelation ? bestLag : 0;
}
