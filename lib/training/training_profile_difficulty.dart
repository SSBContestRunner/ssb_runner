part of 'training_profile.dart';

/// Every audio knob of one difficulty, grouped per receive layer.
///
/// The classes in this part are deliberately private: they only exist so the
/// [TrainingDifficulty] values stay inside the four-parameter constructor limit.
class _DifficultyAudio {
  const new({
    required this.playbackRate,
    required this.noise,
    required this.qsb,
    required this.pileup,
  });

  final double playbackRate;
  final _DifficultyNoise noise;
  final _DifficultyQsb qsb;
  final _DifficultyPileup pileup;
}

/// The receiver noise bed: SNR budget, QRN and narrow-band interference.
class _DifficultyNoise {
  const new({
    required this.target,
    required this.qrn,
    required this.interference,
    this.adjacentBabbleDb,
  });

  final _SnrTargets target;
  final _QrnLevel qrn;
  final Set<NoiseInterference> interference;
  final double? adjacentBabbleDb;
}

/// The intended SNR and the in-signal noise floor, both in dB.
class _SnrTargets {
  const new({required this.targetSnrDb, required this.snrNoiseDb});

  final double targetSnrDb;
  final double snrNoiseDb;
}

/// QRN bursts per second and their peak level relative to the hiss, in dB.
class _QrnLevel {
  const new({required this.rate, required this.peakDb});

  final double rate;
  final double peakDb;
}

/// The QSB fade envelope depth and rate.
class _DifficultyQsb {
  const new({required this.depth, required this.rate});

  final double depth;
  final double rate;
}

/// The pile-up layer: caller layout and the mix applied to each caller.
class _DifficultyPileup {
  const new({required this.layout, required this.mix});

  final _PileupLayout layout;
  final _PileupMix mix;
}

/// How the interfering callers are placed on the timeline.
class _PileupLayout {
  const new({
    required this.callers,
    required this.gapRangeMs,
    required this.letterGapSamples,
    required this.frequencyOffsetHz,
  });

  final int callers;
  final ({int min, int max}) gapRangeMs;
  final int letterGapSamples;
  final int frequencyOffsetHz;
}

/// The gains, headroom and competitor level of the pile-up mix.
class _PileupMix {
  const new({
    required this.interfererGains,
    required this.headroom,
    required this.voice,
    required this.competitorSnrDb,
  });

  final List<double> interfererGains;
  final double headroom;
  final _PileupVoice voice;
  final double competitorSnrDb;
}

/// Per-station voice spread: speech rate and timbre tilt.
class _PileupVoice {
  const new({required this.speedSpread, required this.timbreDb});

  final double speedSpread;
  final double timbreDb;
}
