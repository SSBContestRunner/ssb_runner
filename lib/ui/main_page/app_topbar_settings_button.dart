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
        IconButton.filledTonal(
          tooltip: l10n.settingsTitle,
          style: IconButton.styleFrom(
            backgroundColor: scheme.secondaryContainer,
            foregroundColor: scheme.onSecondaryContainer,
            minimumSize: const Size(40, 40),
            fixedSize: const Size(40, 40),
            shape: const CircleBorder(),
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
