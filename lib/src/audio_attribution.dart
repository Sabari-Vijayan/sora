import 'dart:math' as math;
import 'dart:typed_data';

import 'bleed_removal.dart';
import 'time_alignment.dart';

const speakerFrameMicros = 100000;
const _pcmSamplesPerSpeakerFrame = 1600;

class SpeakerFrameAttribution {
  const SpeakerFrameAttribution({required this.owners, required this.offsetFrames});

  final Map<int, Set<String>> owners;
  final Map<String, int> offsetFrames;

  int offsetMicros(String participantId) =>
      (offsetFrames[participantId] ?? 0) * speakerFrameMicros;
}

/// Assigns each 100 ms host-time frame to its dominant close microphone(s).
/// A per-track lower-percentile RMS estimates each phone's noise floor.
Map<int, Set<String>> assignSpeakerFrames(
  Map<int, Map<String, double>> frameRms,
) {
  final byParticipant = <String, List<double>>{};
  for (final levels in frameRms.values) {
    for (final entry in levels.entries) {
      if (entry.value > 0 && entry.value.isFinite) {
        byParticipant.putIfAbsent(entry.key, () => []).add(entry.value);
      }
    }
  }
  final floors = <String, double>{};
  for (final entry in byParticipant.entries) {
    final levels = entry.value..sort();
    final index = ((levels.length - 1) * 0.15).floor();
    final floor = levels[index];
    floors[entry.key] = floor > 0.0001 ? floor : 0.0001;
  }

  return {
    for (final entry in frameRms.entries)
      entry.key: dominantSpeakers([
        for (final level in entry.value.entries)
          AudioFrame(
            participantId: level.key,
            rms: level.value,
            noiseFloor: floors[level.key] ?? 0.0001,
          ),
      ]),
  };
}

/// Refines each participant's ping offset against the host RMS envelope, then
/// computes speaker ownership on the aligned 100 ms timeline.
SpeakerFrameAttribution refineSpeakerFrameAttribution(
  Map<int, Map<String, double>> frameRms,
) {
  final tracks = <String, Map<int, double>>{};
  for (final entry in frameRms.entries) {
    for (final level in entry.value.entries) {
      final track = tracks.putIfAbsent(level.key, () => <int, double>{});
      final previous = track[entry.key];
      if (previous == null || level.value > previous) track[entry.key] = level.value;
    }
  }
  final referenceId = tracks.containsKey('host')
      ? 'host'
      : tracks.isEmpty
          ? null
          : tracks.keys.first;
  if (referenceId == null) {
    return const SpeakerFrameAttribution(owners: {}, offsetFrames: {});
  }
  final offsets = <String, int>{};
  for (final entry in tracks.entries) {
    if (entry.key == referenceId) continue;
    offsets[entry.key] = estimateEnvelopeOffsetFrames(
      tracks[referenceId]!,
      entry.value,
    );
  }
  final aligned = <int, Map<String, double>>{};
  for (final entry in tracks.entries) {
    final shift = offsets[entry.key] ?? 0;
    for (final frame in entry.value.entries) {
      final key = frame.key + shift;
      final levels = aligned.putIfAbsent(key, () => <String, double>{});
      final previous = levels[entry.key];
      if (previous == null || frame.value > previous) levels[entry.key] = frame.value;
    }
  }
  return SpeakerFrameAttribution(
    owners: assignSpeakerFrames(aligned),
    offsetFrames: offsets,
  );
}

/// Mutes non-owner 100 ms frames in a chunk, retaining close overlaps when
/// both phones are clearly speaking. Inputs/outputs are normalized PCM floats.
Float32List suppressNonOwnerFrames({
  required Float32List samples,
  required int chunkStartMicros,
  required String participantId,
  required Map<int, Set<String>> owners,
}) {
  final output = Float32List.fromList(samples);
  for (var start = 0; start < output.length; start += _pcmSamplesPerSpeakerFrame) {
    final remaining = output.length - start;
    final count = remaining < _pcmSamplesPerSpeakerFrame
        ? remaining
        : _pcmSamplesPerSpeakerFrame;
    final centerMicros = chunkStartMicros +
        ((start + count / 2) * 1000000 / 16000).round();
    final bucket = (centerMicros / speakerFrameMicros).round();
    if (!(owners[bucket]?.contains(participantId) ?? false)) {
      output.fillRange(start, start + count, 0);
    }
  }
  return output;
}

/// Computes a 100 ms RMS envelope with each frame keyed to host wall time.
Map<int, double> pcmFrameRms(Float32List samples, int startMicros) {
  final frames = <int, double>{};
  for (var start = 0; start < samples.length; start += _pcmSamplesPerSpeakerFrame) {
    final next = start + _pcmSamplesPerSpeakerFrame;
    final end = next < samples.length ? next : samples.length;
    var squareSum = 0.0;
    for (var index = start; index < end; index++) {
      squareSum += samples[index] * samples[index];
    }
    final rms = math.sqrt(squareSum / (end - start));
    final centerMicros = startMicros +
        (((start + end) / 2) * 1000000 / 16000).round();
    frames[(centerMicros / speakerFrameMicros).round()] = rms;
  }
  return frames;
}
