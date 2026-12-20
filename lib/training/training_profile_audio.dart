part of 'training_profile.dart';

final Map<String, ResolvedDifficulty> _resolvedDifficultyCache =
    <String, ResolvedDifficulty>{};

/// Cached resolution of one official preset for [mode].
///
/// [ResolvedDifficulty] is immutable and official presets are compiled in, so
/// the same value can be shared by every session, prewarm key and UI summary.
ResolvedDifficulty cachedResolvedDifficulty(
  TrainingDifficulty difficulty,
  TrainingMode mode,
) => _resolvedDifficultyCache.putIfAbsent(
  '${difficulty.id}|${mode.id}',
  () => resolveDifficulty(
    DifficultyPresetRegistry.configForId(difficulty.id)!,
    modeId: mode.id,
  ),
);

/// Session-level training parameters. Two independent seeds keep the question
/// sequence reproducible without the audio environment (and vice versa).
class AudioTrainingProfile {
  /// Legacy constructor for the three official presets.
  const new({
    required this._difficulty,
    required this.seeds,
    required this.volume,
    this.mode = TrainingMode.run,
  }) : _resolved = null;

  /// Constructor for a resolved (official or custom) difficulty snapshot.
  const new resolved({
    required this._resolved,
    required this.seeds,
    required this.volume,
    this.mode = TrainingMode.run,
  }) : _difficulty = null;

  final TrainingDifficulty? _difficulty;
  final ResolvedDifficulty? _resolved;

  /// The question and audio seeds of the session.
  final TrainingSeeds seeds;

  /// Operator volume applied to both inbound speech and the noise bed.
  final double volume;

  /// The training mode this environment is prepared for.
  final TrainingMode mode;

  int get audioSeed => seeds.audioSeed;

  /// The single immutable difficulty value this session uses.
  ResolvedDifficulty get resolved =>
      _resolved ?? cachedResolvedDifficulty(_difficulty!, mode);

  /// Official preset identity; custom configs report their source preset.
  TrainingDifficulty get difficulty =>
      _difficulty ?? TrainingDifficulty.fromId(resolved.config.sourcePresetId);

  double get playbackRate => resolved.playbackRate;

  double get noiseBedGain => resolved.noise.environment.gain;

  bool get isPileup => mode == TrainingMode.pileup;

  /// Whether the environment bed has any audible source at all.
  bool get hasEnvironmentBed => resolved.noise.environment.active;

  /// Bed gain after the operator volume is applied.
  ///
  /// The same volume also scales inbound speech, so changing it moves the whole
  /// receive path and never changes the SNR.
  double get bedVolume => noiseBedGain * volume;

  double get snrNoiseDb => resolved.noise.clip.relativeDb;

  /// Target RMS of the actual generated bed for pile-up.
  ///
  /// The player divides this by the measured bed RMS, so QRN and narrow-band
  /// interference cannot silently swallow the competitors.
  double get pileupDesiredBedRms =>
      resolved.pileup?.mix.desiredBedRms(referenceSpeechRms) ?? 0;

  double get qrnRate => resolved.environment.qrn?.rate ?? 0;
  double get qrnPeakDb => resolved.environment.qrn?.db ?? 0;
  Set<NoiseInterference> get interference => <NoiseInterference>{
    if (resolved.environment.qrm.beatWhistleDb != null ||
        resolved.environment.qrm.cwDb != null)
      NoiseInterference.heterodyneWhistle,
    if (resolved.environment.qrm.offsetSpeechDb != null)
      NoiseInterference.mainsHum,
    if (resolved.environment.qrm.rttyDb != null) NoiseInterference.digitalHash,
    if (resolved.environment.adjacent != null)
      NoiseInterference.adjacentChannelBabble,
  };

  /// Pile-up is a voice-separation exercise, so the in-signal noise is 3 dB
  /// quieter than the same difficulty in Run mode.
  static const double pileupSnrNoiseReliefDb = 3;

  double get qsbDepth => resolved.environment.qsb?.depth ?? 0;
  double get qsbRate => resolved.environment.qsb?.rate ?? 0;
  int get pileupMinGapMs => resolved.pileup?.timing.minGapMs ?? 0;
  int get pileupMaxGapMs => resolved.pileup?.timing.maxGapMs ?? 0;
  List<double> get pileupInterfererGains =>
      resolved.pileup?.mix.separation.gains ?? const <double>[];
  double get pileupHeadroom => resolved.pileup?.mix.separation.headroom ?? 1;
  double get pileupSpeedSpread => resolved.pileup?.mix.spread.speedSpread ?? 0;
  double get pileupTimbreDb => resolved.pileup?.mix.spread.timbreDb ?? 0;
  int get pileupLetterGapSamples =>
      resolved.pileup?.timing.letterGapSamples ?? 0;
  int get pileupFrequencyOffsetHz =>
      resolved.pileup?.mix.spread.frequencyOffsetHz ?? 0;
  double get pileupCompetitorSnrDb => resolved.pileup?.mix.competitorSnrDb ?? 0;
  double? get adjacentBabbleDb => resolved.environment.adjacent?.splatterDb;
}
