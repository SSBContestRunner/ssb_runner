import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/contest_type/station_exchange.dart';
import 'package:ssb_runner/contest_type/station_exchange_validation.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/settings/settings_issue.dart';

/// Single source of truth for "can this run start?".
///
/// Both the start button and the settings drawer look it up, so the gate can
/// never drift between the two surfaces. The result is ordered: callsign,
/// duration, then station exchange fields.
List<SettingsIssue> checkSettingsReadiness({
  required AppSettings settings,
  required DxccManager dxccManager,
}) {
  final issues = <SettingsIssue>[..._identityIssues(settings)];
  final callsign = settings.stationCallsign;
  // Without a callsign the exchange values cannot be derived, so reporting
  // them would only add noise on top of the callsign issue.
  if (callsign.isEmpty) {
    return issues;
  }
  issues.addAll(_exchangeIssues(settings, dxccManager, callsign));
  return issues;
}

List<SettingsIssue> _identityIssues(AppSettings settings) {
  final issues = <SettingsIssue>[];
  if (settings.stationCallsign.isEmpty) {
    issues.add(
      const SettingsIssue(
        kind: SettingsIssueKind.callsignMissing,
        target: (
          tab: SettingsTab.contestStation,
          sectionId: 'myStation',
          fieldId: 'stationCallsign',
          fieldLabel: 'Callsign',
          focusKey: SettingsFocusKeys.stationCallsign,
        ),
      ),
    );
  }
  if (settings.contestDuration <= 0) {
    issues.add(
      const SettingsIssue(
        kind: SettingsIssueKind.durationMissing,
        target: (
          tab: SettingsTab.training,
          sectionId: null,
          fieldId: 'duration',
          fieldLabel: 'Duration',
          focusKey: SettingsFocusKeys.trainingDuration,
        ),
      ),
    );
  }
  return issues;
}

List<SettingsIssue> _exchangeIssues(
  AppSettings settings,
  DxccManager dxccManager,
  String callsign,
) {
  // The readiness gate follows the effective contest so an armed replay
  // validates the station fields of the session that is about to run.
  final definition = ContestRegistry.byId(settings.effectiveContestId);
  final context = StationExchangeContext(
    config: settings.stationExchangeConfig(definition.id),
    stationCallsign: callsign,
    dxccManager: dxccManager,
  );
  final plan = definition.myExchangePlan(
    stationCallsign: callsign,
    dxccManager: dxccManager,
  );

  return [
    for (final error in validateStationExchangeAll(
      plan: plan,
      context: context,
    ))
      _issueForError(error, context),
  ];
}

SettingsIssue _issueForError(
  StationExchangeValidationError error,
  StationExchangeContext context,
) {
  final field = error.field;
  return SettingsIssue(
    kind: switch (error) {
      StationExchangeMissing() => SettingsIssueKind.exchangeMissing,
      StationExchangeInvalid() => SettingsIssueKind.exchangeInvalid,
      StationExchangeOutOfRange() => SettingsIssueKind.exchangeOutOfRange,
    },
    target: (
      tab: SettingsTab.contestStation,
      sectionId: 'myStation',
      fieldId: field.id,
      fieldLabel: field.label,
      focusKey: SettingsFocusKeys.exchangeField(field.id),
    ),
    value: (
      min: error is StationExchangeOutOfRange ? error.min : null,
      max: error is StationExchangeOutOfRange ? error.max : null,
      current: context.valueOf(field),
    ),
  );
}

/// Groups issues by drawer tab so the tab bar can badge the pages that still
/// need work.
Map<SettingsTab, int> settingsIssueCountsByTab(List<SettingsIssue> issues) {
  final counts = <SettingsTab, int>{};
  for (final issue in issues) {
    counts[issue.tab] = (counts[issue.tab] ?? 0) + 1;
  }
  return counts;
}
