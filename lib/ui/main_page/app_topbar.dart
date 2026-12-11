import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/audio/audio_monitor_ui.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/settings/settings_readiness.dart';
import 'package:ssb_runner/ui/main_page/challenge_accept_dialog.dart';
import 'package:ssb_runner/ui/main_page/key_reference_launcher.dart';
import 'package:ssb_runner/ui/main_page/release_channel_controls.dart';
import 'package:ssb_runner/ui/main_page/settings_cubits.dart';
import 'package:ssb_runner/ui/main_page/settings_sheet_launcher.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

class AppTopbar extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final settings = context.read<AppSettings>();
    final contest = context.watch<ContestSettingCubit>().state;
    final options = context.watch<TrainingOptionsCubit>().state;
    final callsign = context.watch<StationCallsignCubit>().state;
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SizedBox(
      height: 64,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          children: [
            const _BrandMark(),
            const SizedBox(width: 12),
            Container(width: 1, height: 28, color: scheme.outlineVariant),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    contest.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 1),
                  Text(
                    '${l10n.trainingModeLabelById(options.mode.id)}'
                    ' · '
                    '${l10n.trainingDifficultyLabel(options.difficulty)}'
                    ' · '
                    '${callsign.isEmpty ? '—' : callsign}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppDataText.style(
                      context,
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                      letterSpacing: 0.4,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: l10n.challengeEntryTooltip,
              onPressed: () => showChallengeAcceptDialog(context),
              icon: const Icon(Icons.emoji_events_outlined),
            ),
            IconButton(
              tooltip: l10n.keyboardReference,
              onPressed: () => showKeyReferenceDialog(
                context,
                settings: settings,
                canCustomize: !context.read<ContestManager>().isContestRunning,
              ),
              icon: const Icon(Icons.keyboard_outlined),
            ),
            IconButton(
              tooltip: l10n.toggleTheme,
              onPressed: () {
                settings.themeMode = isDark ? ThemeMode.light : ThemeMode.dark;
              },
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
            ValueListenableBuilder<int>(
              valueListenable: settings.settingsRevision,
              builder: (context, _, _) {
                final hasIssues = checkSettingsReadiness(
                  settings: settings,
                  dxccManager: context.read<DxccManager>(),
                ).isNotEmpty;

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
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _BrandMark extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 38,
          height: 38,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: scheme.primary,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Image.asset(
            'assets/logo/logo_mark.png',
            key: const Key('appBrandMark'),
            color: scheme.onPrimary,
            colorBlendMode: BlendMode.srcIn,
          ),
        ),
        const SizedBox(width: 10),
        Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'SSB Runner',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (AppInfo.isNightly || AppInfo.channelSwitchUri != null) ...[
                  const SizedBox(width: 6),
                  const ReleaseChannelBadge(),
                ],
              ],
            ),
            const SizedBox(height: 1),
            const AppVersionLabel(),
          ],
        ),
      ],
    );
  }
}
