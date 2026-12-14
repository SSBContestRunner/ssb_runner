part of 'training_profile.dart';

/// Session-level training parameters. Two independent seeds keep the question
/// sequence reproducible without the audio environment (and vice versa).
class AudioTrainingProfile {
  const new({
    required this.difficulty,
    required this.seeds,
    required this.volume,
    this.mode = TrainingMode.run,
  });

  final TrainingDifficulty difficulty;

  /// The question and audio seeds of the session.
  final TrainingSeeds seeds;

  /// Operator volume applied to both inbound speech and the noise bed.
  final double volume;

  /// The training mode this environment is prepared for.
  ///
  /// It changes how the noise budget is spent: pile-up works several copyable
  /// stations, so the floor is calibrated against the weakest competitor
  /// instead of the target's SNR.
  final TrainingMode mode;

  int get questionSeed => seeds.questionSeed;
  int get audioSeed => seeds.audioSeed;

  double get playbackRate => difficulty.playbackRate;
  double get noiseBedGain => difficulty.noiseBedGain;

  bool get isPileup => mode == TrainingMode.pileup;

  /// Bed gain after the operator volume is applied.
  ///
  /// The same volume also scales inbound speech, so changing it moves the whole
  /// receive path and never changes the SNR.
  double get bedVolume => noiseBedGain * volume;

  /// Target RMS of the actual generated bed for pile-up.
  ///
  /// The player divides this by the measured bed RMS, so QRN and narrow-band
  /// interference cannot silently swallow the competitors.
  double get pileupDesiredBedRms => difficulty.pileupDesiredBedRms;

  double get qrnRate => difficulty.qrnRate;
  double get qrnPeakDb => difficulty.qrnPeakDb;
  Set<NoiseInterference> get interference => difficulty.interference;

  /// Pile-up is a voice-separation exercise, so the in-signal noise is 3 dB
  /// quieter than the same difficulty in Run mode. The talker bed is calibrated
  /// separately against the weakest competitor, so this relief only stops the
  /// clip noise from eating the remaining SNR budget.
  static const double pileupSnrNoiseReliefDb = 3;

  double get snrNoiseDb =>
      difficulty.snrNoiseDb + (isPileup ? pileupSnrNoiseReliefDb : 0);
  double get qsbDepth => difficulty.qsbDepth;
  double get qsbRate => difficulty.qsbRate;
  int get pileupStaggerSamples => difficulty.pileupStaggerSamples;
  List<double> get pileupInterfererGains => difficulty.pileupInterfererGains;
  double get pileupHeadroom => difficulty.pileupHeadroom;
  double get pileupSpeedSpread => difficulty.pileupSpeedSpread;
  double get pileupTimbreDb => difficulty.pileupTimbreDb;
  int get pileupLetterGapSamples => difficulty.pileupLetterGapSamples;
  int get pileupFrequencyOffsetHz => difficulty.pileupFrequencyOffsetHz;
  double get pileupCompetitorSnrDb => difficulty.pileupCompetitorSnrDb;
  double? get adjacentBabbleDb => difficulty.adjacentBabbleDb;
}
