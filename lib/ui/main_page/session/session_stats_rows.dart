import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/data/score_data.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/ui/main_page/challenge_display_info.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

/// Formats a score with thousands separators.
String formatSessionScore(int value) {
  final digits = value.abs().toString();
  final buffer = StringBuffer();
  for (var index = 0; index < digits.length; index++) {
    if (index > 0 && (digits.length - index) % 3 == 0) {
      buffer.write(',');
    }
    buffer.write(digits[index]);
  }
  return value < 0 ? '-$buffer' : buffer.toString();
}

/// Rate plus QSO/multiplier metrics under the score line. The live speed
/// stream is subscribed here, so the rest of the stats block does not
/// rebuild on every speed tick.
class SessionMetricsRow extends StatelessWidget {
  const new({super.key, required this.activeTarget, required this.score});

  final ChallengeTarget? activeTarget;
  final ScoreData score;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      padding: EdgeInsets.only(top: activeTarget != null ? 8 : 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          const Expanded(child: _RateMetric()),
          const SizedBox(width: 14),
          Container(
            padding: const EdgeInsets.only(left: 14),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: scheme.outlineVariant)),
            ),
            child: _CountMetrics(score: score),
          ),
        ],
      ),
    );
  }
}

/// One-line live opponent/target comparison for an active challenge.
///
/// It sits directly under the verified/raw score line and deliberately uses
/// the verified score, matching the post-session VS card exactly. No extra
/// stream is subscribed: the parent rebuilds on every score broadcast.
class SessionChallengeTargetRow extends StatelessWidget {
  const new({super.key, required this.target, required this.score});

  final ChallengeTarget target;
  final int score;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final delta = score - target.score;
    final name = target.challengerCallsign ?? l10n.challengeAnonymous;
    final style = AppDataText.style(context, fontSize: 11);
    final deltaColor = _deltaColor(context, delta);

    return Container(
      key: const Key('challengeLiveTargetRow'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: scheme.tertiaryContainer.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: scheme.tertiary.withValues(alpha: 0.22)),
      ),
      child: Row(
        children: [
          Icon(Icons.emoji_events_outlined, size: 12, color: scheme.tertiary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              l10n.challengeVsTarget(name, target.score),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            challengeDeltaLabel(l10n, delta),
            maxLines: 1,
            style: style.copyWith(color: deltaColor),
          ),
        ],
      ),
    );
  }

  Color _deltaColor(BuildContext context, int delta) {
    if (delta > 0) return context.semanticColors.onSuccessContainer;
    if (delta == 0) return Theme.of(context).colorScheme.primary;
    return Theme.of(context).colorScheme.onSurfaceVariant;
  }
}

/// Live QSO rate readout; its own speed subscription keeps the score and
/// QSO/multiplier columns from rebuilding on every tick.
class _RateMetric extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final speed = ref.watch(qsoSpeedProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.statRate.toUpperCase(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppDataText.style(
            context,
            fontSize: 11,
            color: scheme.onSurfaceVariant,
            metrics: const AppDataTextMetrics(letterSpacing: 0.5),
          ),
        ),
        const SizedBox(height: 2),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  speed == null ? '---' : speed.toStringAsFixed(1),
                  maxLines: 1,
                  style: AppDataText.style(
                    context,
                    fontSize: 30,
                    metrics: const AppDataTextMetrics(height: 38 / 30),
                  ),
                ),
              ),
            ),
            if (speed != null)
              Padding(
                padding: const EdgeInsets.only(left: 3),
                child: Text(
                  l10n.rateSuffix,
                  style: AppDataText.style(
                    context,
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _CountMetrics extends StatelessWidget {
  const new({required this.score});

  final ScoreData score;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        _SideStat(label: l10n.statQsos, value: formatSessionScore(score.count)),
        const SizedBox(height: 6),
        _SideStat(
          label: l10n.statMultiplier,
          value: formatSessionScore(score.multiple),
        ),
      ],
    );
  }
}

class _SideStat extends StatelessWidget {
  const new({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 104),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppDataText.style(
              context,
              fontSize: 10.5,
              color: scheme.onSurfaceVariant,
              metrics: const AppDataTextMetrics(letterSpacing: 0.4),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            value,
            maxLines: 1,
            style: AppDataText.style(
              context,
              fontSize: 17,
              metrics: const AppDataTextMetrics(height: 22 / 17),
            ),
          ),
        ],
      ),
    );
  }
}
