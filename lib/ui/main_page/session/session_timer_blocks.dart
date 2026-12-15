import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/time_format.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

/// Elapsed time plus the elapsed/remaining readout.
class SessionTimerBlock extends StatelessWidget {
  const new({super.key, required this.totalDuration});

  /// Frozen at start by the session card body, so a settings edit cannot
  /// re-scale the remaining time mid-run.
  final Duration totalDuration;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return Consumer(
      builder: (context, ref, _) {
        final elapsed = ref.watch(sessionElapsedProvider);
        final remaining = Duration(
          seconds: (totalDuration.inSeconds - elapsed.inSeconds).clamp(
            0,
            totalDuration.inSeconds,
          ),
        );

        final metaStyle = AppDataText.style(
          context,
          fontSize: 12,
          color: scheme.onSurfaceVariant,
        );

        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              flex: 3,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  formatDuration(elapsed),
                  maxLines: 1,
                  style: AppDataText.style(
                    context,
                    fontSize: 42,
                    metrics: const AppDataTextMetrics(
                      height: 48 / 42,
                      letterSpacing: 2,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${l10n.elapsedLabel} ${formatDuration(elapsed)}',
                      key: const Key('timerElapsedLabel'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: metaStyle,
                    ),
                    Text(
                      '${l10n.remainingLabel} ${formatDuration(remaining)}',
                      key: const Key('timerRemainingLabel'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: metaStyle,
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Session progress bar with the `0 … total` scale underneath.
class SessionProgressBlock extends StatelessWidget {
  const new({super.key, required this.totalDuration});

  final Duration totalDuration;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return Consumer(
      builder: (context, ref, _) {
        final elapsed = ref.watch(sessionElapsedProvider);
        final totalSeconds = totalDuration.inSeconds;
        final progress = totalSeconds <= 0
            ? 0.0
            : (elapsed.inSeconds / totalSeconds).clamp(0.0, 1.0);
        final metaStyle = AppDataText.style(
          context,
          fontSize: 12,
          color: scheme.onSurfaceVariant,
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(value: progress, minHeight: 6),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('0 ${l10n.durationUnit}', style: metaStyle),
                Text(
                  '${totalDuration.inMinutes} ${l10n.durationUnit}',
                  style: metaStyle,
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
