/// Which settings drawer tab an issue belongs to. The declaration order must
/// match the `TabBar` order, because it is used as the tab index.
enum SettingsTab { contestStation, training, audio, system }

/// Why a setting blocks the next run. Each value maps to an existing l10n key
/// so the copy does not have to be rewritten per language.
enum SettingsIssueKind {
  callsignMissing,
  durationMissing,
  exchangeMissing,
  exchangeInvalid,
  exchangeOutOfRange,
}

/// Stable widget keys used to scroll to and focus the offending field when the
/// settings drawer opens from an issue. They must not depend on the callsign or
/// the contest, otherwise the target moves while the user edits.
abstract final class SettingsFocusKeys {
  static const stationCallsign = 'station-callsign';
  static const trainingDuration = 'training-duration';

  static String exchangeField(String fieldId) => 'exchange:$fieldId';
}

/// One actionable reason that blocks starting a run.
///
/// Localized text is resolved in the UI layer; this model only carries stable
/// ids so it can be produced and asserted without a `BuildContext`.
class SettingsIssue {
  const new({
    required this.kind,
    required this.target,
    this.value = (min: null, max: null, current: null),
  });

  final SettingsIssueKind kind;

  /// Where the issue lives: drawer tab, section, field id/label and focus key.
  final ({
    SettingsTab tab,
    String? sectionId,
    String fieldId,
    String fieldLabel,
    String focusKey,
  })
  target;

  /// Range bounds and the failed value, only set for exchange issues.
  final ({int? min, int? max, String? current}) value;

  SettingsTab get tab => target.tab;
  String? get sectionId => target.sectionId;
  String get fieldId => target.fieldId;
  String get fieldLabel => target.fieldLabel;
  String get focusKey => target.focusKey;
  int? get min => value.min;
  int? get max => value.max;
  String? get currentValue => value.current;
}
