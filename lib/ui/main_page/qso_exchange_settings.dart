import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/ui/main_page/settings_sheet_launcher.dart';

/// Opens the settings drawer on the field that owns the sent exchange.
///
/// Only reachable on standby: a running session is locked by the settings
/// drawer itself, so the lock icon is disabled then.
void openSentExchangeSettings(BuildContext context, WidgetRef ref) {
  final settings = ref.read(appSettingsProvider);
  // Follow the effective contest so an armed replay opens the field the
  // upcoming session actually needs.
  final definition = ContestRegistry.byId(settings.effectiveContestId);
  final plan = definition.myExchangePlan(
    stationCallsign: settings.stationCallsign,
    dxccManager: ref.read(dxccManagerProvider),
  );
  final fieldId = plan.sendsSerial || plan.fields.isEmpty
      ? null
      : plan.fields.first.id;

  showSettingsSheet(
    context,
    focusFieldKey: fieldId == null
        ? null
        : SettingsFocusKeys.exchangeField(fieldId),
  );
}
