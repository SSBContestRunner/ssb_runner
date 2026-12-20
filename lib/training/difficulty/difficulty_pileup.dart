import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/training/difficulty/difficulty_effect.dart';

/// Inter-station overlap tier of a pile-up.
///
/// The tier carries the stable derivation id, gap range and stored code; the
/// audio layer receives all of them through the pileup timing config.
enum PileupOverlap {
  low(1, 'beginner', 500, 800),
  medium(2, 'standard', 350, 600),
  high(3, 'advanced', 250, 450);

  new(this.code, this.derivationId, this.minGapMs, this.maxGapMs);

  final int code;

  /// Identifier mixed into the deterministic gap derivation.
  final String derivationId;
  final int minGapMs;
  final int maxGapMs;

  static PileupOverlap? tryFromCode(Object? value) {
    for (final overlap in values) {
      if (overlap.code == value) return overlap;
    }
    return null;
  }

  static PileupOverlap? tryFromName(String? id) {
    for (final overlap in values) {
      if (overlap.name == id) return overlap;
    }
    return null;
  }
}

/// Fixed counts of one pile-up round.
@immutable
class DifficultyPileupLayout {
  const new({
    required this.stations,
    required this.overlap,
    required this.letterGapMs,
    required this.weakestSnrDb,
  });

  /// Total stations including the target station (2–4).
  final int stations;
  final PileupOverlap overlap;

  /// Base letter gap in milliseconds (20/30/40).
  final int letterGapMs;

  /// Weakest competitor SNR against the ambient noise (6–30 dB).
  final int weakestSnrDb;

  DifficultyPileupLayout copyWith({
    int? stations,
    PileupOverlap? overlap,
    int? letterGapMs,
    int? weakestSnrDb,
  }) => DifficultyPileupLayout(
    stations: stations ?? this.stations,
    overlap: overlap ?? this.overlap,
    letterGapMs: letterGapMs ?? this.letterGapMs,
    weakestSnrDb: weakestSnrDb ?? this.weakestSnrDb,
  );

  @override
  bool operator ==(Object other) =>
      other is DifficultyPileupLayout &&
      (stations, overlap, letterGapMs, weakestSnrDb) ==
          (
            other.stations,
            other.overlap,
            other.letterGapMs,
            other.weakestSnrDb,
          );

  @override
  int get hashCode => Object.hash(stations, overlap, letterGapMs, weakestSnrDb);
}

/// How far the competitor stations differ from the target station.
@immutable
class DifficultySeparation {
  const new({
    required this.volume,
    required this.speed,
    required this.timbre,
    required this.frequency,
  });

  final DifficultyEffect volume;
  final DifficultyEffect speed;
  final DifficultyEffect timbre;
  final DifficultyEffect frequency;

  DifficultySeparation copyWith({
    DifficultyEffect? volume,
    DifficultyEffect? speed,
    DifficultyEffect? timbre,
    DifficultyEffect? frequency,
  }) => DifficultySeparation(
    volume: volume ?? this.volume,
    speed: speed ?? this.speed,
    timbre: timbre ?? this.timbre,
    frequency: frequency ?? this.frequency,
  );

  @override
  bool operator ==(Object other) =>
      other is DifficultySeparation &&
      (volume, speed, timbre, frequency) ==
          (other.volume, other.speed, other.timbre, other.frequency);

  @override
  int get hashCode => Object.hash(volume, speed, timbre, frequency);
}

/// Pile-up layout and competitor separation.
@immutable
class DifficultyPileup {
  const new({required this.layout, required this.separation});

  final DifficultyPileupLayout layout;
  final DifficultySeparation separation;

  DifficultyPileup copyWith({
    DifficultyPileupLayout? layout,
    DifficultySeparation? separation,
  }) => DifficultyPileup(
    layout: layout ?? this.layout,
    separation: separation ?? this.separation,
  );

  @override
  bool operator ==(Object other) =>
      other is DifficultyPileup &&
      other.layout == layout &&
      other.separation == separation;

  @override
  int get hashCode => Object.hash(layout, separation);
}
