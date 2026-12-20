import 'package:ssb_runner/training/difficulty/difficulty_config.dart';
import 'package:ssb_runner/training/difficulty/difficulty_effect.dart';
import 'package:ssb_runner/training/difficulty/difficulty_environment.dart';
import 'package:ssb_runner/training/difficulty/difficulty_incoming.dart';
import 'package:ssb_runner/training/difficulty/difficulty_pileup.dart';

/// One official difficulty preset together with its version.
class DifficultyPreset {
  const new({required this.id, required this.version, required this.config});

  final String id;
  final int version;
  final DifficultyConfig config;
}

/// The three official presets, frozen as the baseline for version 1 mapping.
///
/// The values are the calibrated production simulator parameters from the
/// design §2.1 table. Changing any value requires a new preset version and a
/// new mapping version so existing snapshots and share links stay decodable.
abstract final class DifficultyPresetRegistry {
  static const String customId = 'custom';
  static const String defaultId = 'standard';

  static const List<String> officialIds = ['beginner', 'standard', 'advanced'];
  static const int baselineVersion = 1;

  static const DifficultyConfig beginnerConfig = DifficultyConfig(
    sourcePresetId: 'beginner',
    incoming: DifficultyIncoming(
      voice: DifficultyVoice(
        speedPercent: 100,
        compression: DifficultyTier.weak,
      ),
      noise: DifficultyNoise(
        targetSnrDb: 20,
        receiverHiss: true,
        inSignalNoise: true,
      ),
      signal: DifficultySignal(
        qsb: DifficultyEffect.off(),
        carrierOffset: DifficultyEffect.off(),
        signalVariation: DifficultyEffect.off(),
      ),
      stageHints: true,
    ),
    environment: DifficultyEnvironment(
      qrn: DifficultyEffect.on(),
      qrm: DifficultyQrm(
        beatWhistle: DifficultyEffect.off(),
        cw: DifficultyEffect.off(),
        rtty: DifficultyEffect.off(),
        offsetSpeech: DifficultyEffect.off(),
      ),
      adjacent: DifficultyAdjacent(
        station: DifficultyEffect.off(),
        leak: DifficultyEffect.off(),
        splatter: DifficultyEffect.off(),
      ),
    ),
    pileup: DifficultyPileup(
      layout: DifficultyPileupLayout(
        stations: 2,
        overlap: PileupOverlap.low,
        letterGapMs: 20,
        weakestSnrDb: 26,
      ),
      separation: DifficultySeparation(
        volume: DifficultyEffect.on(),
        speed: DifficultyEffect.on(),
        timbre: DifficultyEffect.on(),
        frequency: DifficultyEffect.off(),
      ),
    ),
  );

  static const DifficultyConfig standardConfig = DifficultyConfig(
    sourcePresetId: 'standard',
    incoming: DifficultyIncoming(
      voice: DifficultyVoice(
        speedPercent: 108,
        compression: DifficultyTier.medium,
      ),
      noise: DifficultyNoise(
        targetSnrDb: 10,
        receiverHiss: true,
        inSignalNoise: true,
      ),
      signal: DifficultySignal(
        qsb: DifficultyEffect.on(DifficultyTier.medium),
        carrierOffset: DifficultyEffect.on(DifficultyTier.medium),
        signalVariation: DifficultyEffect.on(DifficultyTier.medium),
      ),
      stageHints: false,
    ),
    environment: DifficultyEnvironment(
      qrn: DifficultyEffect.on(DifficultyTier.medium),
      qrm: DifficultyQrm(
        beatWhistle: DifficultyEffect.on(DifficultyTier.medium),
        cw: DifficultyEffect.on(DifficultyTier.medium),
        rtty: DifficultyEffect.off(),
        offsetSpeech: DifficultyEffect.on(DifficultyTier.medium),
      ),
      adjacent: DifficultyAdjacent(
        station: DifficultyEffect.on(DifficultyTier.medium),
        leak: DifficultyEffect.on(DifficultyTier.medium),
        splatter: DifficultyEffect.on(DifficultyTier.medium),
      ),
    ),
    pileup: DifficultyPileup(
      layout: DifficultyPileupLayout(
        stations: 3,
        overlap: PileupOverlap.medium,
        letterGapMs: 30,
        weakestSnrDb: 10,
      ),
      separation: DifficultySeparation(
        volume: DifficultyEffect.on(DifficultyTier.medium),
        speed: DifficultyEffect.on(DifficultyTier.medium),
        timbre: DifficultyEffect.on(DifficultyTier.medium),
        frequency: DifficultyEffect.on(DifficultyTier.medium),
      ),
    ),
  );

  static const DifficultyConfig advancedConfig = DifficultyConfig(
    sourcePresetId: 'advanced',
    incoming: DifficultyIncoming(
      voice: DifficultyVoice(
        speedPercent: 118,
        compression: DifficultyTier.strong,
      ),
      noise: DifficultyNoise(
        targetSnrDb: 3,
        receiverHiss: true,
        inSignalNoise: true,
      ),
      signal: DifficultySignal(
        qsb: DifficultyEffect.on(DifficultyTier.strong),
        carrierOffset: DifficultyEffect.on(DifficultyTier.strong),
        signalVariation: DifficultyEffect.on(DifficultyTier.strong),
      ),
      stageHints: false,
    ),
    environment: DifficultyEnvironment(
      qrn: DifficultyEffect.on(DifficultyTier.strong),
      qrm: DifficultyQrm(
        beatWhistle: DifficultyEffect.on(DifficultyTier.strong),
        cw: DifficultyEffect.on(DifficultyTier.strong),
        rtty: DifficultyEffect.on(DifficultyTier.strong),
        offsetSpeech: DifficultyEffect.on(DifficultyTier.strong),
      ),
      adjacent: DifficultyAdjacent(
        station: DifficultyEffect.on(DifficultyTier.strong),
        leak: DifficultyEffect.on(DifficultyTier.strong),
        splatter: DifficultyEffect.on(DifficultyTier.strong),
      ),
    ),
    pileup: DifficultyPileup(
      layout: DifficultyPileupLayout(
        stations: 4,
        overlap: PileupOverlap.high,
        letterGapMs: 40,
        weakestSnrDb: 6,
      ),
      separation: DifficultySeparation(
        volume: DifficultyEffect.on(DifficultyTier.strong),
        speed: DifficultyEffect.on(DifficultyTier.strong),
        timbre: DifficultyEffect.on(DifficultyTier.strong),
        frequency: DifficultyEffect.on(DifficultyTier.medium),
      ),
    ),
  );

  static const List<DifficultyPreset> all = [
    DifficultyPreset(
      id: 'beginner',
      version: baselineVersion,
      config: beginnerConfig,
    ),
    DifficultyPreset(
      id: 'standard',
      version: baselineVersion,
      config: standardConfig,
    ),
    DifficultyPreset(
      id: 'advanced',
      version: baselineVersion,
      config: advancedConfig,
    ),
  ];

  static bool isOfficialId(String? id) => officialIds.contains(id);

  static DifficultyPreset? presetForId(String? id) {
    if (!isOfficialId(id)) return null;
    for (final preset in all) {
      if (preset.id == id) return preset;
    }
    return null;
  }

  static DifficultyConfig? configForId(String? id) => presetForId(id)?.config;

  static DifficultyConfig get defaultConfig => standardConfig;

  static int versionForId(String id) =>
      presetForId(id)?.version ?? baselineVersion;
}
