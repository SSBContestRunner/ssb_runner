import 'package:flutter/foundation.dart' show immutable;

/// Strength tier shared by the adjustable difficulty effects.
///
/// The numeric [code] is the stable value written to settings records, review
/// snapshots and share links; never renumber it.
enum DifficultyTier {
  weak(1),
  medium(2),
  strong(3);

  new(this.code);

  final int code;

  /// Decodes a persisted tier code, or null when the value is not known.
  static DifficultyTier? tryFromCode(Object? value) {
    for (final tier in values) {
      if (tier.code == value) return tier;
    }
    return null;
  }

  /// Next weaker tier, clamped at [weak].
  DifficultyTier get weaker => switch (this) {
    DifficultyTier.strong => DifficultyTier.medium,
    _ => DifficultyTier.weak,
  };

  /// Next stronger tier, clamped at [strong].
  DifficultyTier get stronger => switch (this) {
    DifficultyTier.weak => DifficultyTier.medium,
    _ => DifficultyTier.strong,
  };
}

/// One on/off effect plus the strength it uses when it is on.
///
/// A disabled effect keeps its [tier] as the remembered strength, so turning it
/// back on restores the operator's last choice. Callers must check [enabled]
/// instead of inferring anything from [tier].
@immutable
class DifficultyEffect {
  const new({required this.enabled, required this.tier});

  const new off([this.tier = DifficultyTier.weak]) : enabled = false;

  const new on([this.tier = DifficultyTier.weak]) : enabled = true;

  final bool enabled;
  final DifficultyTier tier;

  DifficultyEffect withEnabled({required bool value}) =>
      DifficultyEffect(enabled: value, tier: tier);

  DifficultyEffect withTier(DifficultyTier value) =>
      DifficultyEffect(enabled: enabled, tier: value);

  @override
  bool operator ==(Object other) =>
      other is DifficultyEffect &&
      other.enabled == enabled &&
      other.tier == tier;

  @override
  int get hashCode => Object.hash(enabled, tier);
}
