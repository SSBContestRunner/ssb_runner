import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/ui/diagnostics_actions.dart';

/// Divider, verbose logging switch and the diagnostics export buttons.
class SettingsDiagnosticsSection extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<SettingsDiagnosticsSection> createState() =>
      _SettingsDiagnosticsSectionState();
}

class _SettingsDiagnosticsSectionState
    extends ConsumerState<SettingsDiagnosticsSection> {
  late bool _verbose = ref.read(appSettingsProvider).verboseLogging;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Divider(color: scheme.outlineVariant),
        const SizedBox(height: 4),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _verbose,
          title: Text(
            l10n.verboseLogging,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          subtitle: Text(l10n.verboseLoggingSubtitle),
          onChanged: (value) {
            ref.read(settingsStateProvider.notifier).verboseLogging = value;
            setState(() => _verbose = value);
          },
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => copyDiagnosticSummary(context),
                icon: const Icon(Icons.copy, size: 18),
                label: Text(l10n.copyDiagnostics),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => exportDiagnosticArchive(context),
                icon: const Icon(Icons.archive_outlined, size: 18),
                label: Text(l10n.exportLogs),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
