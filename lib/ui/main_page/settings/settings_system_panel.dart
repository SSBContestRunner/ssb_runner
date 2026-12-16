import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/ui/main_app/app_preferences_providers.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_channel_section.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_controls.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_diagnostics_section.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_history_section.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_shortcuts_section.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_update_section.dart';

/// Fourth settings page: language, shortcuts, diagnostics, storage and build.
class SettingsSystemPanel extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _LanguageSelector(),
          const SizedBox(height: 16),
          const SettingsShortcutsSection(),
          const SettingsDiagnosticsSection(),
          const SettingsHistorySection(),
          const SettingsChannelSection(),
          if (PlatformCapabilities.supportsInAppUpdate) ...[
            const SizedBox(height: 16),
            const SettingsUpdateSection(),
          ],
          const SizedBox(height: 16),
          SettingsPanelNote(
            icon: Icons.check_circle_outline,
            text: l10n.settingsAutoSaveNote,
          ),
        ],
      ),
    );
  }
}

class _LanguageSelector extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final language = ref.watch(appLanguageProvider);

    return settingsMenu<AppLanguage>(
      spec: (
        enabled: true,
        label: l10n.language,
        value: language,
        options: [
          SettingsSelectOption(
            value: AppLanguage.auto,
            label: l10n.languageAuto,
          ),
          SettingsSelectOption(
            value: AppLanguage.english,
            label: l10n.languageEnglish,
          ),
          SettingsSelectOption(
            value: AppLanguage.simplifiedChinese,
            label: l10n.languageSimplifiedChinese,
          ),
          SettingsSelectOption(
            value: AppLanguage.traditionalChinese,
            label: l10n.languageTraditionalChinese,
          ),
          SettingsSelectOption(
            value: AppLanguage.japanese,
            label: l10n.languageJapanese,
          ),
        ],
        onSelected: (value) {
          if (value != null) {
            ref.read(appLanguageProvider.notifier).language = value;
          }
        },
      ),
    );
  }
}
