import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/difficulty/difficulty_config.dart';
import 'package:ssb_runner/training/difficulty/difficulty_edit.dart';
import 'package:ssb_runner/training/difficulty/difficulty_effect.dart';
import 'package:ssb_runner/training/difficulty/difficulty_effect_edit.dart';
import 'package:ssb_runner/training/difficulty/difficulty_pileup.dart';

/// Display strings of the custom-profile editor and summary, shared by the
/// settings page and its tests.

String difficultyTierLabel(AppLocalizations l10n, DifficultyTier tier) =>
    switch (tier) {
      DifficultyTier.weak => l10n.difficultyTierWeak,
      DifficultyTier.medium => l10n.difficultyTierMedium,
      DifficultyTier.strong => l10n.difficultyTierStrong,
    };

String difficultyOverlapLabel(AppLocalizations l10n, PileupOverlap overlap) =>
    switch (overlap) {
      PileupOverlap.low => l10n.difficultyOverlapLow,
      PileupOverlap.medium => l10n.difficultyOverlapMedium,
      PileupOverlap.high => l10n.difficultyOverlapHigh,
    };

String difficultySpeedText(int speedPercent) =>
    '${(speedPercent / 100).toStringAsFixed(2)}×';

String difficultyDbText(int value) => '$value dB';

String difficultyToggleText(AppLocalizations l10n, {required bool value}) =>
    value ? l10n.difficultyToggleOn : l10n.difficultyToggleOff;

bool difficultyHasBaseNoise(DifficultyConfig config) =>
    config.incoming.noise.receiverHiss || config.incoming.noise.inSignalNoise;

String _effectName(AppLocalizations l10n, DifficultyEffectId id) {
  final names = <DifficultyEffectId, String>{
    DifficultyEffectId.qsb: 'QSB',
    DifficultyEffectId.qrn: 'QRN',
    DifficultyEffectId.cw: 'CW',
    DifficultyEffectId.rtty: 'RTTY',
    DifficultyEffectId.offset: l10n.difficultyItemOffset,
    DifficultyEffectId.variation: l10n.difficultyItemVariation,
    DifficultyEffectId.whistle: l10n.difficultyItemWhistle,
    DifficultyEffectId.speech: l10n.difficultyItemSpeech,
    DifficultyEffectId.adjacent: l10n.difficultyItemAdjacent,
    DifficultyEffectId.leak: l10n.difficultyItemLeak,
    DifficultyEffectId.splatter: l10n.difficultyItemSplatter,
    DifficultyEffectId.volume: l10n.difficultyItemVolume,
    DifficultyEffectId.pace: l10n.difficultyItemPace,
    DifficultyEffectId.tone: l10n.difficultyItemTone,
    DifficultyEffectId.frequency: l10n.difficultyItemFreq,
  };
  return names[id] ?? '';
}

const List<DifficultyEffectId> _summaryEffects = [
  DifficultyEffectId.qsb,
  DifficultyEffectId.offset,
  DifficultyEffectId.variation,
  DifficultyEffectId.qrn,
  DifficultyEffectId.whistle,
  DifficultyEffectId.cw,
  DifficultyEffectId.rtty,
  DifficultyEffectId.speech,
  DifficultyEffectId.adjacent,
];

/// Active interference names shown in the collapsed summary, or the
/// "no interference" copy when every source is off.
String difficultyInterferenceSummary(
  AppLocalizations l10n,
  DifficultyConfig config,
) {
  final names = <String>[
    if (config.incoming.noise.receiverHiss) l10n.difficultyItemBed,
    if (config.incoming.noise.inSignalNoise) l10n.difficultyItemClip,
    for (final id in _summaryEffects)
      if (isEffectActive(config, id)) _effectName(l10n, id),
  ];
  if (names.isEmpty) return l10n.difficultyNoInterference;
  final separator = l10n.localeName == 'en' ? ', ' : '、';
  return names.join(separator);
}
