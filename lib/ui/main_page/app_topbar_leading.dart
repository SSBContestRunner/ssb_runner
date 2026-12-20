import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/ui/main_page/release_channel_controls.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

/// Brand mark and version block at the start of the topbar.
class AppTopbarBrand extends StatelessWidget {
  const new({super.key});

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

/// Name of the active contest and the selected training setup.
class AppTopbarTitle extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final contest = ref.watch(effectiveContestProvider);
    final options = ref.watch(trainingOptionsProvider);
    final callsign = ref.watch(stationCallsignProvider);
    final scheme = Theme.of(context).colorScheme;

    return Column(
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
          '${l10n.difficultyProfileLabel(options.resolvedDifficulty)}'
          ' · '
          '${callsign.isEmpty ? '—' : callsign}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppDataText.style(
            context,
            fontSize: 12,
            color: scheme.onSurfaceVariant,
            metrics: const AppDataTextMetrics(letterSpacing: 0.4),
          ),
        ),
      ],
    );
  }
}
