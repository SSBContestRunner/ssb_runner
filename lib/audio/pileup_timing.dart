import 'dart:math';

const int _samplesPerMillisecond = 24;
const int _softTargetDurationMs = 4500;

/// Final timing schedule of one pile-up mix.
class PileupTimingPlan {
  const new({
    required this.startMs,
    required this.offsetSamples,
    required this.compressed,
    required this.estimatedDurationMs,
  });

  /// Final start time of every station after the overall playback speed, in
  /// milliseconds, aligned with the input station order.
  final List<int> startMs;

  /// Mix-time sample offset of every station at 24 kHz before the player's
  /// overall playback resampling.
  final List<int> offsetSamples;

  /// Whether any drawn gap had to be shortened to stay near the soft target.
  final bool compressed;

  /// Maximum of `startMs[i] + durationMs[i]` over every station.
  final int estimatedDurationMs;
}

/// Converts processed station sample counts and drawn inter-station gaps into
/// a deterministic pile-up schedule.
///
/// Durations are estimated after the overall playback speed
/// (`samples / (24 × playbackRate)` rounded up). The 4,500 ms target is soft:
/// stations are never truncated or dropped, and a station that is too long to
/// fit only pushes the affected gaps down towards [minGapMs].
PileupTimingPlan planPileupTiming({
  required List<int> stationSamples,
  required List<int> drawnGapsMs,
  required int minGapMs,
  required double playbackRate,
}) {
  final stationCount = stationSamples.length;
  if (stationCount == 0) {
    return const PileupTimingPlan(
      startMs: <int>[],
      offsetSamples: <int>[],
      compressed: false,
      estimatedDurationMs: 0,
    );
  }
  if (drawnGapsMs.length != stationCount - 1) {
    throw ArgumentError.value(
      drawnGapsMs,
      'drawnGapsMs',
      'Expected ${stationCount - 1} gaps for $stationCount stations',
    );
  }

  final durations = <int>[
    for (final samples in stationSamples)
      (samples / (_samplesPerMillisecond * playbackRate)).ceil(),
  ];

  if (stationCount == 1) {
    return PileupTimingPlan(
      startMs: const <int>[0],
      offsetSamples: const <int>[0],
      compressed: false,
      estimatedDurationMs: durations.first,
    );
  }

  final latestStartMs = _computeLatestStartMs(durations, minGapMs);
  final (:startMs, :compressed) = _scheduleStarts(drawnGapsMs, latestStartMs);
  final offsetSamples = <int>[
    for (final start in startMs)
      (start * _samplesPerMillisecond * playbackRate).round(),
  ];

  return PileupTimingPlan(
    startMs: startMs,
    offsetSamples: offsetSamples,
    compressed: compressed,
    estimatedDurationMs: _estimateDurationMs(startMs, durations),
  );
}

List<int> _computeLatestStartMs(List<int> durations, int minGapMs) {
  final stationCount = durations.length;
  final latestStartMs = List<int>.filled(stationCount, 0);
  for (var index = stationCount - 1; index >= 1; index--) {
    var latest = _softTargetDurationMs - durations[index];
    if (index + 1 < stationCount) {
      latest = min(latest, latestStartMs[index + 1] - minGapMs);
    }
    latestStartMs[index] = max(latest, index * minGapMs);
  }
  return latestStartMs;
}

({List<int> startMs, bool compressed}) _scheduleStarts(
  List<int> drawnGapsMs,
  List<int> latestStartMs,
) {
  final stationCount = latestStartMs.length;
  final startMs = List<int>.filled(stationCount, 0);
  var compressed = false;
  for (var index = 1; index < stationCount; index++) {
    final drawnStart = startMs[index - 1] + drawnGapsMs[index - 1];
    startMs[index] = min(drawnStart, latestStartMs[index]);
    if (startMs[index] - startMs[index - 1] < drawnGapsMs[index - 1]) {
      compressed = true;
    }
  }
  return (startMs: startMs, compressed: compressed);
}

int _estimateDurationMs(List<int> startMs, List<int> durations) {
  var estimatedDurationMs = 0;
  for (var index = 0; index < startMs.length; index++) {
    estimatedDurationMs = max(
      estimatedDurationMs,
      startMs[index] + durations[index],
    );
  }
  return estimatedDurationMs;
}
