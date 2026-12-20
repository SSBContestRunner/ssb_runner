import 'package:ssb_runner/training/difficulty/difficulty_effect.dart';

/// Version 1 mapping from logical difficulty controls to physical parameters.
///
/// Every table is keyed by [DifficultyTier]. The numbers are calibration
/// constants: changing one requires bumping [version] and the preset version
/// so old snapshots keep their original meaning.
abstract final class DifficultyMapping {
  static const int version = 1;

  static const int minSpeedPercent = 80;
  static const int maxSpeedPercent = 130;
  static const int minSnrDb = 0;
  static const int maxSnrDb = 30;
  static const int minStations = 2;
  static const int maxStations = 4;
  static const int minWeakestSnrDb = 6;
  static const int maxWeakestSnrDb = 30;

  /// Allowed read-only letter-gap choices, in milliseconds.
  static const List<int> letterGapChoicesMs = [20, 30, 40];
  static const double samplesPerMs = 24;

  /// When both noise sources are on, clip noise sits this far below the total.
  static const double snrClipOffsetDb = 10;

  /// In-signal noise relief applied while a pile-up round plays.
  static const double pileupClipReliefDb = 3;

  /// Playback-gain ceiling when the bed only carries intermittent layers.
  static const double intermittentGainCeiling = 4;

  static const Map<DifficultyTier, double> compressionDrive = {
    DifficultyTier.weak: 1.15,
    DifficultyTier.medium: 1.55,
    DifficultyTier.strong: 1.85,
  };

  static const Map<DifficultyTier, ({double depth, double rate})> qsb = {
    DifficultyTier.weak: (depth: 0.06, rate: 0.35),
    DifficultyTier.medium: (depth: 0.10, rate: 0.50),
    DifficultyTier.strong: (depth: 0.22, rate: 1.00),
  };

  static const Map<DifficultyTier, double> carrierOffsetHz = {
    DifficultyTier.weak: 10,
    DifficultyTier.medium: 20,
    DifficultyTier.strong: 35,
  };

  static const Map<DifficultyTier, ({double min, double max})> variationDb = {
    DifficultyTier.weak: (min: -1.0, max: 1.5),
    DifficultyTier.medium: (min: -1.5, max: 2.0),
    DifficultyTier.strong: (min: -1.5, max: 2.5),
  };

  static const Map<DifficultyTier, ({double db, double rate})> qrn = {
    DifficultyTier.weak: (db: -6, rate: 1.5),
    DifficultyTier.medium: (db: 0, rate: 3.5),
    DifficultyTier.strong: (db: 2, rate: 5.5),
  };

  static const Map<DifficultyTier, double> beatWhistleDb = {
    DifficultyTier.weak: -12,
    DifficultyTier.medium: -9,
    DifficultyTier.strong: -6,
  };

  static const Map<DifficultyTier, double> cwDb = {
    DifficultyTier.weak: -8,
    DifficultyTier.medium: -5,
    DifficultyTier.strong: -1.5,
  };

  static const Map<DifficultyTier, double> rttyDb = {
    DifficultyTier.weak: -8,
    DifficultyTier.medium: -6.5,
    DifficultyTier.strong: -5.5,
  };

  static const Map<DifficultyTier, double> offsetSpeechDb = {
    DifficultyTier.weak: -8,
    DifficultyTier.medium: -5,
    DifficultyTier.strong: -2,
  };

  static const Map<DifficultyTier, double> adjacentLevelDb = {
    DifficultyTier.weak: 22,
    DifficultyTier.medium: 28,
    DifficultyTier.strong: 34,
  };

  static const Map<DifficultyTier, double> adjacentLeakDb = {
    DifficultyTier.weak: 30,
    DifficultyTier.medium: 33,
    DifficultyTier.strong: 35,
  };

  static const Map<DifficultyTier, double> adjacentSplatterDb = {
    DifficultyTier.weak: -9,
    DifficultyTier.medium: -6,
    DifficultyTier.strong: -3,
  };

  static const Map<DifficultyTier, List<double>> separationGains = {
    DifficultyTier.weak: [0.794328, 0.630957, 0.501187],
    DifficultyTier.medium: [0.841395, 0.707946, 0.594603],
    DifficultyTier.strong: [0.841395, 0.749894, 0.707946],
  };

  static const Map<DifficultyTier, double> separationHeadroom = {
    DifficultyTier.weak: 1.0,
    DifficultyTier.medium: 0.90,
    DifficultyTier.strong: 0.80,
  };

  static const Map<DifficultyTier, double> speedSpread = {
    DifficultyTier.weak: 0.04,
    DifficultyTier.medium: 0.06,
    DifficultyTier.strong: 0.07,
  };

  static const Map<DifficultyTier, double> timbreSpreadDb = {
    DifficultyTier.weak: 2,
    DifficultyTier.medium: 3,
    DifficultyTier.strong: 4,
  };

  static const Map<DifficultyTier, double> frequencyOffsetHz = {
    DifficultyTier.weak: 25,
    DifficultyTier.medium: 50,
    DifficultyTier.strong: 75,
  };
}
