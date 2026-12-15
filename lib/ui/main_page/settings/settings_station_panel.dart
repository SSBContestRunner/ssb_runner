import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_controls.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_station_callsign.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_station_exchange.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_station_preview.dart';

/// Station callsign and the exchange fields the active contest asks for.
class SettingsStationPanel extends ConsumerWidget {
  const new({super.key, required this.enabled, required this.focusedIssue});

  final bool enabled;
  final SettingsIssue? focusedIssue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final definition = ref.watch(effectiveContestProvider);
    final callsign = ref.watch(stationCallsignProvider);
    final dxccManager = ref.read(dxccManagerProvider);
    final issue = focusedIssue;

    // The plan depends on the station callsign, so this rebuilds when the
    // callsign changes (ARRL/JIDX switch on DXCC).
    final plan = definition.myExchangePlan(
      stationCallsign: callsign,
      dxccManager: dxccManager,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        SettingsFieldAnchor(
          focusKey: SettingsFocusKeys.stationCallsign,
          child: SettingsCallsignField(
            enabled: enabled,
            focusedIssue: issue?.focusKey == SettingsFocusKeys.stationCallsign
                ? issue
                : null,
          ),
        ),
        // CQ WPX derives the serial from completed QSOs, so it has no field to
        // configure; an input-shaped read-only box was mistaken for one.
        if (plan.sendsSerial)
          SettingsPanelNote(
            icon: Icons.info_outline,
            text: l10n.stationSerialAutoHint,
          ),
        for (final field in plan.fields)
          SettingsFieldAnchor(
            focusKey: SettingsFocusKeys.exchangeField(field.id),
            child: SettingsStationExchangeInput(
              key: ValueKey('${definition.id}-${field.id}-$callsign'),
              field: field,
              enabled: enabled,
              issue:
                  issue?.focusKey == SettingsFocusKeys.exchangeField(field.id)
                  ? issue
                  : null,
            ),
          ),
        // Connects the configured value (`5`) to what is actually read out
        // (`05`), so the console preview does not look like a bug.
        Padding(
          // 12px column spacing + 4px keeps the MD3 16px rhythm.
          padding: const EdgeInsets.only(top: 4),
          child: SettingsStationSentPreview(
            definitionId: definition.id,
            plan: plan,
          ),
        ),
      ],
    );
  }
}
