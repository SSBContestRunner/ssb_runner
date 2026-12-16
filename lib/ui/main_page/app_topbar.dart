import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/ui/main_app/app_preferences_providers.dart';
import 'package:ssb_runner/ui/main_page/app_topbar_leading.dart';
import 'package:ssb_runner/ui/main_page/audio_monitor_widgets.dart';
import 'package:ssb_runner/ui/main_page/challenge_accept_dialog.dart';
import 'package:ssb_runner/ui/main_page/key_reference_launcher.dart';
import 'package:ssb_runner/ui/main_page/settings_sheet_launcher.dart';
import 'package:ssb_runner/ui/main_page/update_topbar.dart';

/// Fixed-height header with the brand, the active contest and the app actions.
class AppTopbar extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SizedBox(
      height: 64,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          children: [
            const AppTopbarBrand(),
            const SizedBox(width: 12),
            Container(width: 1, height: 28, color: scheme.outlineVariant),
            const SizedBox(width: 12),
            const Expanded(child: AppTopbarTitle()),
            const SizedBox(width: 8),
            const UpdateTopbarSlot(),
            IconButton(
              tooltip: l10n.challengeEntryTooltip,
              onPressed: () => showChallengeAcceptDialog(context),
              icon: const Icon(Icons.emoji_events_outlined),
            ),
            IconButton(
              tooltip: l10n.keyboardReference,
              onPressed: () => showKeyReferenceDialog(
                context,
                settings: ref.read(appSettingsProvider),
                canCustomize: !ref.read(isContestRunningProvider),
              ),
              icon: const Icon(Icons.keyboard_outlined),
            ),
            IconButton(
              tooltip: l10n.toggleTheme,
              onPressed: () => ref.read(appThemeModeProvider.notifier).toggle(),
              icon: Icon(
                isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              ),
            ),
            // Only present while the output is unusable; normal state keeps the
            // topbar unchanged (design D2).
            buildAudioStatusBadge(),
            const SizedBox(width: 4),
            // Settings live in a drawer now, so the entry point itself carries
            // the "something still needs attention" signal.
            _buildSettingsButton(context, ref, l10n, scheme),
          ],
        ),
      ),
    );
  }

  Widget _buildSettingsButton(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) {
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
