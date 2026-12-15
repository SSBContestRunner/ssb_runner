import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_arming.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_contest_fields.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_controls.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_station_panel.dart';

/// First settings page: contest, rules and the operator's station.
class SettingsContestStationPanel extends ConsumerWidget {
  const new({super.key, required this.focusedIssue});

  final SettingsIssue? focusedIssue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final settings = ref.watch(settingsStateProvider);
    final isRunning = isSettingsLockedByRun(ref);
    final pendingReplay = settings.pendingReplay;
    final pendingChallenge = settings.pendingChallenge;
    final activeChallenge = activeChallengeInfo(ref);
    final enabled = !isRunning;
    final contestLocked =
        isRunning || pendingReplay != null || pendingChallenge != null;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...contestArmedBanners(
            pendingReplay: pendingReplay,
            pendingChallenge: pendingChallenge,
            activeChallenge: activeChallenge,
          ),
          // An active challenge banner already explains the lock and the
          // restore-on-end behaviour, so do not stack the generic note.
          if (isRunning && activeChallenge == null) ...[
            SettingsPanelNote(
              icon: Icons.info_outline,
              text: l10n.settingsRunningLock,
            ),
            const SizedBox(height: 16),
          ],
          SettingsSectionTitle(text: l10n.settingsContestSection),
          const SizedBox(height: 10),
          SettingsContestFields(enabled: !contestLocked),
          const SizedBox(height: 12),
          const SettingsContestRulesRow(),
          const SizedBox(height: 20),
          Divider(color: Theme.of(context).colorScheme.outlineVariant),
          const SizedBox(height: 20),
          SettingsSectionTitle(text: l10n.myStation),
          const SizedBox(height: 10),
          SettingsStationPanel(enabled: enabled, focusedIssue: focusedIssue),
        ],
      ),
    );
  }
}
