import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// Localized labels for domain enums and station/contest metadata.
///
/// Domain objects keep their stable ids so persisted history and settings stay
/// valid; only the display text is resolved through these extensions.
extension DomainL10n on AppLocalizations {
  String trainingModeLabel(TrainingMode mode) => switch (mode) {
    TrainingMode.run => modeRun,
    TrainingMode.searchAndPounce => modeSearchAndPounce,
    TrainingMode.pileup => modePileup,
  };

  String trainingModeLabelById(String? id) =>
      trainingModeLabel(TrainingMode.fromId(id));

  /// One-line explanation of what the selected training mode asks the operator
  /// to do. Pile-up users need the target cue: the first, strongest caller.
  String trainingModeDescription(TrainingMode mode) => switch (mode) {
    TrainingMode.run => modeRunDescription,
    TrainingMode.searchAndPounce => modeSearchAndPounceDescription,
    TrainingMode.pileup => modePileupDescription,
  };

  String trainingDifficultyLabel(TrainingDifficulty difficulty) =>
      switch (difficulty) {
        TrainingDifficulty.beginner => difficultyBeginner,
        TrainingDifficulty.standard => difficultyStandard,
        TrainingDifficulty.advanced => difficultyAdvanced,
      };

  String trainingDifficultyLabelById(String? id) =>
      trainingDifficultyLabel(TrainingDifficulty.fromId(id));

  String phonicTypeLabel(PhonicType type) => switch (type) {
    PhonicType.standard => phonicStandard,
    PhonicType.location => phonicLocation,
    PhonicType.mixed => phonicMixed,
  };

  String incomingAccentLabel(IncomingAccent accent) => switch (accent) {
    IncomingAccent.auto => accentAuto,
    IncomingAccent.us => accentUs,
    IncomingAccent.uk => accentUk,
    IncomingAccent.japan => accentJapan,
    IncomingAccent.russia => accentRussia,
    IncomingAccent.india => accentIndiaSea,
  };

  /// [fallback] keeps unknown/new contest fields readable if a translation is
  /// missing.
  String stationFieldLabel(String id, String fallback) => switch (id) {
    'cqZone' => fieldCqZone,
    'ituZone' => fieldItuZone,
    'stateProvince' => fieldStateProvince,
    'power' => fieldPower,
    'prefecture' => fieldPrefecture,
    _ => fallback,
  };

  String? stationFieldHelper(String id) => switch (id) {
    'stateProvince' => helperStateProvince,
    'power' => helperPower,
    'prefecture' => helperPrefecture,
    _ => null,
  };

  String contestExchangeLabel(String contestId, String fallback) =>
      switch (contestId) {
        'CQ-WPX' => contestExchangeCqWpx,
        'CQ-WW-SSB' => contestExchangeCqWw,
        'ARRL-DX' => contestExchangeArrlDx,
        'IARU-HF' => contestExchangeIaruHf,
        'JIDX-SSB' => contestExchangeJidx,
        _ => fallback,
      };

  String settingsTabLabel(SettingsTab tab) => switch (tab) {
    SettingsTab.contestStation => settingsTabContestStation,
    SettingsTab.training => settingsTabTraining,
    SettingsTab.audio => settingsTabAudio,
    SettingsTab.system => settingsTabSystem,
  };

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
      switch (contestId) {
        'CQ-WPX' => contestRulesCqWpx,
        'CQ-WW-SSB' => contestRulesCqWw,
        'ARRL-DX' => contestRulesArrlDx,
        'IARU-HF' => contestRulesIaruHf,
        'JIDX-SSB' => contestRulesJidx,
        _ => fallback,
      };
}
