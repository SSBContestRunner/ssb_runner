import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/training/difficulty/difficulty_environment.dart';
import 'package:ssb_runner/training/difficulty/difficulty_incoming.dart';
import 'package:ssb_runner/training/difficulty/difficulty_pileup.dart';

/// Complete, mode-agnostic difficulty configuration.
///
/// Every profile — an official preset, the custom slot and the per-run
/// snapshot — is one of these values. Runtime code never branches on a preset
/// name; it uses the resolved difficulty produced by the resolver instead.
@immutable
class DifficultyConfig {
  const new({
    required this.sourcePresetId,
    required this.incoming,
    required this.environment,
    required this.pileup,
  });

  /// Id of the official preset this configuration was based on.
  ///
  /// It is provenance only (shown as "From ..."), never a runtime switch.
  final String sourcePresetId;

  final DifficultyIncoming incoming;
  final DifficultyEnvironment environment;
  final DifficultyPileup pileup;

  DifficultyConfig copyWith({
    String? sourcePresetId,
    DifficultyIncoming? incoming,
    DifficultyEnvironment? environment,
    DifficultyPileup? pileup,
  }) => DifficultyConfig(
    sourcePresetId: sourcePresetId ?? this.sourcePresetId,
    incoming: incoming ?? this.incoming,
    environment: environment ?? this.environment,
    pileup: pileup ?? this.pileup,
  );

  @override
  bool operator ==(Object other) =>
      other is DifficultyConfig &&
      (sourcePresetId, incoming, environment, pileup) ==
          (
            other.sourcePresetId,
            other.incoming,
            other.environment,
            other.pileup,
          );

  @override
  int get hashCode =>
      Object.hash(sourcePresetId, incoming, environment, pileup);
}
