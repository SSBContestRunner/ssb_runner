import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/ui/main_page/key_reference_dialog.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_arming.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_controls.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_dialogs.dart';

/// Function-key reference and past-session rows.
class SettingsShortcutsSection extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final settings = ref.watch(appSettingsProvider);
    final isRunning = isSettingsLockedByRun(ref);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsListRow(
          content: (
            icon: Icons.keyboard_outlined,
            title: l10n.functionKeysTitle,
            subtitle: l10n.settingsFunctionKeysRowSubtitle,
          ),
          onTap: isRunning
              ? null
              : () => showKeyReferenceDialog(
                  context,
                  settings: settings,
                  canCustomize: true,
                ),
        ),
        SettingsListRow(
          content: (
            icon: Icons.history,
            title: l10n.pastSessionsTitle,
            subtitle: isRunning
                ? l10n.pastSessionsUnavailableWhileRunning
                : l10n.settingsHistoryRowSubtitle,
          ),
          onTap: isRunning
              ? null
              : () => showDialog<void>(
                  context: context,
                  builder: (_) =>
                      SettingsSessionHistoryDialog(settings: settings),
                ),
        ),
      ],
    );
  }
}
