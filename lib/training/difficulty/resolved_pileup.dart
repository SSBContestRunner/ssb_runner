import 'dart:math';

import 'package:ssb_runner/training/difficulty/difficulty_pileup.dart';

/// Inclusive gap range of one overlap tier, in milliseconds.
class PileupGapRange {
  const new({required this.minMs, required this.maxMs});

  final int minMs;
  final int maxMs;
}

/// Effective pile-up timing contract shared with the audio layer.
///
/// The audio layer reads the range, derivation id and algorithm version from
/// here instead of re-deriving them from the logical overlap tier.
class PileupTimingConfig {
  const new({
    required this.overlap,
    required this.range,
    required this.letterGapSamples,
    required this.algorithmVersion,
  });

  final PileupOverlap overlap;
  final PileupGapRange range;
  final int letterGapSamples;
  final int algorithmVersion;

  /// Stable identifier mixed into the deterministic gap derivation.
  String get derivationId => overlap.derivationId;

  int get minGapMs => range.minMs;
  int get maxGapMs => range.maxMs;
}

/// Competitor gains and mix headroom derived from the volume spread tier.
class ResolvedSeparation {
  const new({required this.gains, required this.headroom});

  /// Linear gain of each competitor, in playback order.
  final List<double> gains;
  final double headroom;
}

/// Speech-rate, timbre and frequency spread of the competitors.
class ResolvedPileupSpread {
  const new({
    required this.speedSpread,
    required this.timbreDb,
    required this.frequencyOffsetHz,
  });

  final double speedSpread;
  final double timbreDb;
  final int frequencyOffsetHz;
}

/// Effective mixing parameters of one pile-up round.
class ResolvedPileupMix {
  const new({
    required this.stations,
    required this.separation,
    required this.spread,
    required this.competitorSnrDb,
  });

  /// Total stations including the target station.
  final int stations;
  final ResolvedSeparation separation;
  final ResolvedPileupSpread spread;

  /// Minimum SNR the weakest competitor keeps above the environment bed.
  final double competitorSnrDb;

  int get interfererCount => stations - 1;

  /// RMS the generated bed must reach to keep the weakest competitor above it.
  double desiredBedRms(double referenceSpeechRms) {
    final weakest = separation.gains.reduce(min) * separation.headroom;
    return referenceSpeechRms *
        weakest *
        pow(10, -competitorSnrDb / 20).toDouble();
  }
}

/// Everything the pile-up layer needs; null on non-pile-up sessions.
class ResolvedPileup {
  const new({required this.mix, required this.timing});

  final ResolvedPileupMix mix;
  final PileupTimingConfig timing;
}
