import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/training/difficulty/difficulty_config.dart';
import 'package:ssb_runner/training/difficulty/difficulty_presets.dart';

/// The operator's persisted difficulty choice: an official preset or the
/// custom slot, plus the saved slot itself.
///
/// The slot is kept even while an official preset is selected, so switching
/// back to custom restores the last saved configuration. Runtime code always
/// resolves a selection through the resolver instead of reading [presetId]
/// directly.
@immutable
class DifficultySelection {
  const new preset(this.presetId, [this.slot]);

  const new custom(DifficultyConfig config)
    : presetId = DifficultyPresetRegistry.customId,
      slot = config;

  /// Selected identity: an official id or [DifficultyPresetRegistry.customId].
  final String presetId;

  /// Saved custom slot, or null before custom was ever saved.
  final DifficultyConfig? slot;

  bool get isCustom => presetId == DifficultyPresetRegistry.customId;

  /// Official preset the configuration is based on, for the "From ..." label.
  String get basisId => isCustom
      ? (slot?.sourcePresetId ?? DifficultyPresetRegistry.defaultId)
      : presetId;

  /// The config this selection currently points at, before validation.
  DifficultyConfig get activeConfig {
    final custom = slot;
    if (isCustom && custom != null) return custom;
    return DifficultyPresetRegistry.configForId(presetId) ??
        DifficultyPresetRegistry.defaultConfig;
  }

  /// Same selection with a different slot (or none) while keeping the choice.
  DifficultySelection withSlot(DifficultyConfig? slot) =>
      isCustom && slot == null
      ? const DifficultySelection.preset(DifficultyPresetRegistry.defaultId)
      : DifficultySelection.preset(presetId, slot);

  DifficultySelection selectPreset(String presetId) =>
      DifficultySelection.preset(presetId, slot);

  DifficultySelection selectCustom() {
    final current = slot ?? DifficultyPresetRegistry.defaultConfig;
    return DifficultySelection.custom(current);
  }

  @override
  bool operator ==(Object other) =>
      other is DifficultySelection &&
      other.presetId == presetId &&
      other.slot == slot;

  @override
  int get hashCode => Object.hash(presetId, slot);
}
