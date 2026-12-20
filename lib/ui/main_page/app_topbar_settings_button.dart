import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/ui/main_page/settings_sheet_launcher.dart';

class AppTopbarSettingsButton extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final hasIssues = ref.watch(settingsReadinessProvider).isNotEmpty;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        // Settings is a secondary action. Keeping it as a standard icon
        // button leaves the wide tonal listening review entry as the top
        // bar's only emphasized action, as Material 3 recommends.
        IconButton(
          tooltip: l10n.settingsTitle,
          style: IconButton.styleFrom(
            minimumSize: const Size(40, 40),
            fixedSize: const Size(40, 40),
          ),
          onPressed: () => showSettingsSheet(context),
          icon: const Icon(Icons.settings_outlined, size: 20),
        ),
        if (hasIssues)
          Positioned(
            top: 2,
            right: 2,
            child: IgnorePointer(
              child: Container(
                key: const Key('settingsIssueBadge'),
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.error,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
