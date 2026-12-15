import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/ui/main_page/challenge_display_info.dart';
import 'package:ssb_runner/ui/main_page/challenge_status_capsule.dart';
import 'package:ssb_runner/ui/main_page/replay_armed_banner.dart';
import 'package:ssb_runner/ui/main_page/replay_status_capsule.dart';
import 'package:ssb_runner/ui/main_page/session/session_card_view.dart';
import 'package:ssb_runner/ui/main_page/session/session_header_capsules.dart';
import 'package:ssb_runner/ui/main_page/session/session_status_chip.dart';

/// Title, status chip and metadata line of the session card.
class SessionHeader extends StatelessWidget {
  const new({super.key, required this.view});

  final SessionCardView view;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final titleStyle = Theme.of(context).textTheme.titleMedium;

    return ConstrainedBox(
      key: const Key('sessionHeader'),
      // Grows with the text scale instead of clipping the metadata line.
      constraints: const BoxConstraints(minHeight: 68),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final capsules = SessionHeaderCapsules.fit(
              context: context,
              view: view,
              available: constraints.maxWidth,
              titleStyle: titleStyle,
            );
            return Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildTitleRow(context, l10n, capsules, titleStyle),
                const SizedBox(height: 1),
                _MetadataLine(
                  items: _metadataItems(
                    l10n: l10n,
                    arming: view.arming,
                    contestName: view.contestName,
                    duration: view.totalDuration.inMinutes,
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                  maxWidth: constraints.maxWidth,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildTitleRow(
    BuildContext context,
    AppLocalizations l10n,
    SessionHeaderCapsules capsules,
    TextStyle? titleStyle,
  ) {
    final arming = view.arming;
    final pendingReplay = arming.pendingReplay;
    final displayChallenge = arming.displayChallenge;

    return Row(
      children: [
        Flexible(
          child: Text(
            l10n.sessionTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: titleStyle,
          ),
        ),
        const SizedBox(width: 8),
        SessionStatusChip(status: view.status, compact: capsules.compactStatus),
        if (pendingReplay != null) ...[
          const SizedBox(width: 6),
          ReplayStatusCapsule(
            pending: pendingReplay,
            duration: view.totalDuration.inMinutes,
            showTime: capsules.showTime,
          ),
        ],
        if (displayChallenge != null) ...[
          const SizedBox(width: 6),
          ChallengeStatusCapsule(
            info: displayChallenge,
            showTarget: capsules.showChallengeTarget,
          ),
        ],
      ],
    );
  }
}

/// Header facts with whole-item hiding.
///
/// Items are measured with the same text style they render with and removed in
/// priority order, so a narrow card never shows an ellipsis or an orphaned
/// separator.
enum _HeaderItem { contest, mode, difficulty, duration }

/// Builds the metadata items in render order.
Map<_HeaderItem, String> _metadataItems({
  required AppLocalizations l10n,
  required SessionArming arming,
  required String contestName,
  required int duration,
}) {
  final replay = arming.pendingReplay;
  final challenge = arming.displayChallenge;
  final items = <_HeaderItem, String>{
    _HeaderItem.contest: _contestLabel(contestName, replay, challenge),
  };

  if (challenge != null) {
    items[_HeaderItem.mode] = challengeModeLabel(l10n, challenge);
    items[_HeaderItem.difficulty] = challengeDifficultyLabel(l10n, challenge);
  } else if (replay != null) {
    items[_HeaderItem.mode] = replayModeLabel(l10n, replay);
    items[_HeaderItem.difficulty] = replayDifficultyLabel(l10n, replay);
  }

  items[_HeaderItem.duration] = '$duration ${l10n.durationUnit}';
  return items;
}

String _contestLabel(
  String fallback,
  PendingReplay? replay,
  ChallengeDisplayInfo? challenge,
) {
  if (challenge != null) return challengeContestLabel(challenge);
  if (replay != null) return replayContestLabel(replay);
  return fallback;
}

/// Metadata line that drops whole items until it fits the available width.
class _MetadataLine extends StatelessWidget {
  const new({required this.items, required this.style, required this.maxWidth});

  final Map<_HeaderItem, String> items;
  final TextStyle? style;
  final double maxWidth;

  static const List<_HeaderItem> _hideOrder = [
    _HeaderItem.duration,
    _HeaderItem.contest,
    _HeaderItem.difficulty,
    _HeaderItem.mode,
  ];

  @override
  Widget build(BuildContext context) {
    final visible = _visibleItems(context);

    return Row(
      key: const Key('sessionHeaderMetadata'),
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var index = 0; index < visible.length; index++) ...[
          if (index > 0) Text(' · ', maxLines: 1, style: style),
          Text(visible[index].value, maxLines: 1, style: style),
        ],
      ],
    );
  }

  /// Duration goes first (the timer and progress bar already repeat it), then
  /// the contest name (the card subtitle owns it), then difficulty, leaving
  /// mode last because it decides how the session behaves.
  List<MapEntry<_HeaderItem, String>> _visibleItems(BuildContext context) {
    final metrics = _measure(context);
    final hidden = <_HeaderItem>{};
    for (final key in _hideOrder) {
      final visible = items.entries.where(
        (entry) => !hidden.contains(entry.key),
      );
      if (_measuredWidth(visible, metrics) <= maxWidth - 2) {
        break;
      }
      if (items.containsKey(key)) {
        hidden.add(key);
      }
    }
    return items.entries.where((entry) => !hidden.contains(entry.key)).toList();
  }

  _LineMetrics _measure(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    return (
      style: style,
      scaler: scaler,
      direction: direction,
      separator: measureText(' · ', style, scaler, direction),
    );
  }

  static double _measuredWidth(
    Iterable<MapEntry<_HeaderItem, String>> visible,
    _LineMetrics metrics,
  ) {
    var width = 0.0;
    var count = 0;
    for (final entry in visible) {
      width += measureText(
        entry.value,
        metrics.style,
        metrics.scaler,
        metrics.direction,
      );
      count++;
    }
    if (count == 0) return 0;
    return width + metrics.separator * (count - 1);
  }
}

typedef _LineMetrics = ({
  TextStyle? style,
  TextScaler scaler,
  TextDirection direction,
  double separator,
});
