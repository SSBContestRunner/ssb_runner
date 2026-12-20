import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/training/difficulty/difficulty_presets.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolved.dart';
import 'package:ssb_runner/training/difficulty/difficulty_snapshot.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// Resolves one localized string from the active [AppLocalizations].
typedef _LabelOf = String Function(AppLocalizations l10n);

/// `TrainingMode` -> one-line mode label.
final Map<TrainingMode, _LabelOf> _modeLabels = {
  TrainingMode.run: (l10n) => l10n.modeRun,
  TrainingMode.searchAndPounce: (l10n) => l10n.modeSearchAndPounce,
  TrainingMode.pileup: (l10n) => l10n.modePileup,
};

/// `TrainingMode` -> what the operator has to do in that mode.
final Map<TrainingMode, _LabelOf> _modeDescriptions = {
  TrainingMode.run: (l10n) => l10n.modeRunDescription,
  TrainingMode.searchAndPounce: (l10n) => l10n.modeSearchAndPounceDescription,
  TrainingMode.pileup: (l10n) => l10n.modePileupDescription,
};

/// `TrainingDifficulty` -> difficulty label.
final Map<TrainingDifficulty, _LabelOf> _difficultyLabels = {
  TrainingDifficulty.beginner: (l10n) => l10n.difficultyBeginner,
  TrainingDifficulty.standard: (l10n) => l10n.difficultyStandard,
  TrainingDifficulty.advanced: (l10n) => l10n.difficultyAdvanced,
};

/// `PhonicType` -> alphabet label.
final Map<PhonicType, _LabelOf> _phonicLabels = {
  PhonicType.standard: (l10n) => l10n.phonicStandard,
  PhonicType.location: (l10n) => l10n.phonicLocation,
  PhonicType.mixed: (l10n) => l10n.phonicMixed,
};

/// `IncomingAccent` -> accent label.
final Map<IncomingAccent, _LabelOf> _accentLabels = {
  IncomingAccent.auto: (l10n) => l10n.accentAuto,
  IncomingAccent.us: (l10n) => l10n.accentUs,
  IncomingAccent.uk: (l10n) => l10n.accentUk,
  IncomingAccent.japan: (l10n) => l10n.accentJapan,
  IncomingAccent.russia: (l10n) => l10n.accentRussia,
  IncomingAccent.india: (l10n) => l10n.accentIndiaSea,
  IncomingAccent.china: (l10n) => l10n.accentChina,
};

/// `SettingsTab` -> drawer tab label.
final Map<SettingsTab, _LabelOf> _tabLabels = {
  SettingsTab.contestStation: (l10n) => l10n.settingsTabContestStation,
  SettingsTab.training: (l10n) => l10n.settingsTabTraining,
  SettingsTab.audio: (l10n) => l10n.settingsTabAudio,
  SettingsTab.system: (l10n) => l10n.settingsTabSystem,
};

/// Station exchange field id -> label. Unknown ids stay readable via the
/// caller's fallback.
final Map<String, _LabelOf> _fieldLabels = {
  'cqZone': (l10n) => l10n.fieldCqZone,
  'ituZone': (l10n) => l10n.fieldItuZone,
  'stateProvince': (l10n) => l10n.fieldStateProvince,
  'power': (l10n) => l10n.fieldPower,
  'prefecture': (l10n) => l10n.fieldPrefecture,
};

/// Station exchange field id -> helper text; absent ids have no helper.
final Map<String, _LabelOf> _fieldHelpers = {
  'stateProvince': (l10n) => l10n.helperStateProvince,
  'power': (l10n) => l10n.helperPower,
  'prefecture': (l10n) => l10n.helperPrefecture,
};

/// Contest id -> exchange label. Unknown ids stay readable via the fallback.
final Map<String, _LabelOf> _contestExchangeLabels = {
  'CQ-WPX': (l10n) => l10n.contestExchangeCqWpx,
  'CQ-WW-SSB': (l10n) => l10n.contestExchangeCqWw,
  'ARRL-DX': (l10n) => l10n.contestExchangeArrlDx,
  'IARU-HF': (l10n) => l10n.contestExchangeIaruHf,
  'JIDX-SSB': (l10n) => l10n.contestExchangeJidx,
};

/// Contest id -> multi-line rule summary. Unknown ids stay readable via the
/// fallback.
final Map<String, _LabelOf> _contestRuleSummaries = {
  'CQ-WPX': (l10n) => l10n.contestRulesCqWpx,
  'CQ-WW-SSB': (l10n) => l10n.contestRulesCqWw,
  'ARRL-DX': (l10n) => l10n.contestRulesArrlDx,
  'IARU-HF': (l10n) => l10n.contestRulesIaruHf,
  'JIDX-SSB': (l10n) => l10n.contestRulesJidx,
};

/// Localized labels for domain enums and station/contest metadata.
///
/// Domain objects keep their stable ids so persisted history and settings stay
/// valid; only the display text is resolved through these extensions.
extension DomainL10n on AppLocalizations {
  String trainingModeLabel(TrainingMode mode) => _modeLabels[mode]!(this);

  String trainingModeLabelById(String? id) =>
      trainingModeLabel(TrainingMode.fromId(id));

  /// One-line explanation of what the selected training mode asks the operator
  /// to do. Pile-up users need the target cue: the first, strongest caller.
  String trainingModeDescription(TrainingMode mode) =>
      _modeDescriptions[mode]!(this);

  String trainingDifficultyLabel(TrainingDifficulty difficulty) =>
      _difficultyLabels[difficulty]!(this);

  String trainingDifficultyLabelById(String? id) {
    if (id == DifficultyPresetRegistry.customId) return difficultyCustom;
    return trainingDifficultyLabel(TrainingDifficulty.fromId(id));
  }

  /// Label of a custom profile based on [sourceId], e.g. "Custom (from
  /// Beginner)".
  String difficultyCustomLabel(String sourceId) =>
      difficultyCustomFrom(trainingDifficultyLabelById(sourceId));

  /// Display label for a resolved profile, aware of the custom identity.
  String difficultyProfileLabel(ResolvedDifficulty difficulty) {
    if (difficulty.identity.isCustom) {
      return difficultyCustomLabel(difficulty.identity.sourcePresetId);
    }
    return trainingDifficultyLabelById(difficulty.identity.presetId);
  }

  /// Display label for a stored id plus optional snapshot (review, share,
  /// banners). Unknown ids stay readable as-is.
  String difficultyNameById(String? id, {DifficultySnapshot? snapshot}) {
    if (id == DifficultyPresetRegistry.customId) {
      final source =
          snapshot?.config.sourcePresetId ?? DifficultyPresetRegistry.defaultId;
      return difficultyCustomLabel(source);
    }
    if (DifficultyPresetRegistry.isOfficialId(id)) {
      return trainingDifficultyLabelById(id);
    }
    return id ?? '';
  }

  String phonicTypeLabel(PhonicType type) => _phonicLabels[type]!(this);

  String incomingAccentLabel(IncomingAccent accent) =>
      _accentLabels[accent]!(this);

  /// [fallback] keeps unknown/new contest fields readable if a translation is
  /// missing.
  String stationFieldLabel(String id, String fallback) =>
      _fieldLabels[id]?.call(this) ?? fallback;

  String? stationFieldHelper(String id) => _fieldHelpers[id]?.call(this);

  String contestExchangeLabel(String contestId, String fallback) =>
      _contestExchangeLabels[contestId]?.call(this) ?? fallback;

  String settingsTabLabel(SettingsTab tab) => _tabLabels[tab]!(this);

  /// Section inside a drawer tab. Unknown ids stay readable as-is.
  String settingsSectionLabel(String id) => switch (id) {
    'myStation' => myStation,
    _ => id,
  };

  /// The problem itself, reusing the existing validation copy.
  String settingsIssueMessage(SettingsIssue issue) {
    final field = stationFieldLabel(issue.fieldId, issue.fieldLabel);
    return switch (issue.kind) {
      SettingsIssueKind.callsignMissing => callsignRequired,
      SettingsIssueKind.durationMissing => durationRequired,
      SettingsIssueKind.exchangeMissing => fieldRequired(field),
      SettingsIssueKind.exchangeInvalid => fieldInvalid(field),
      SettingsIssueKind.exchangeOutOfRange => fieldRange(
        field,
        issue.min ?? 0,
        issue.max ?? 0,
      ),
    };
  }

  /// Where to fix it, e.g. `Settings › Contest & station › My station`.
  String settingsIssuePath(SettingsIssue issue) {
    final tab = settingsTabLabel(issue.tab);
    final section = issue.sectionId;
    if (section == null) return settingsPath(tab);
    return settingsPathWithSection(tab, settingsSectionLabel(section));
  }

  /// Multi-line rule summary for the Contest help dialog. Lines are separated
  /// by `\n`; unknown ids fall back to the definition's English text.
  String contestRulesSummary(String contestId, String fallback) =>
      _contestRuleSummaries[contestId]?.call(this) ?? fallback;
}
