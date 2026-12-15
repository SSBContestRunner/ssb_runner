import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/ui/main_page/replay_armed_banner.dart';

/// The anchored popover that explains an armed replay and offers to cancel it.
///
/// The cancel path stays pinned to the bottom, even when the details above ever
/// need to scroll.
class ReplayDetailsPanel extends StatelessWidget {
  const new({
    super.key,
    required this.replay,
    required this.bounds,
    required this.callbacks,
  });

  final ({PendingReplay pending, int duration}) replay;
  final ({double width, double maxHeight}) bounds;
  final ({VoidCallback onCancel, VoidCallback onClose}) callbacks;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Material(
      key: const Key('replayDetailPanel'),
      elevation: 12,
      color: scheme.surfaceContainerLow,
      shadowColor: scheme.shadow,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: SizedBox(
        width: bounds.width,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: bounds.maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildHeader(context),
                      const SizedBox(height: 8),
                      ..._buildFields(context),
                      const SizedBox(height: 10),
                      ..._buildNotes(context),
                      const SizedBox(height: 4),
                    ],
                  ),
                ),
              ),
              _buildFooter(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: Text(
            l10n.replayDetailTitle,
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(color: scheme.primary),
          ),
        ),
        IconButton(
          onPressed: callbacks.onClose,
          tooltip: l10n.replayPanelCollapse,
          icon: const Icon(Icons.close, size: 18),
          color: scheme.onSurfaceVariant,
        ),
      ],
    );
  }

  /// Contest/mode and difficulty/duration, two fields per row.
  List<Widget> _buildFields(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final pending = replay.pending;
    final mode = replayModeLabel(l10n, pending);
    final difficulty = replayDifficultyLabel(l10n, pending);
    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _DetailField(
              label: l10n.settingsContest,
              value: replayContestLabel(pending),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _DetailField(label: l10n.replayPanelModeLabel, value: mode),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _DetailField(
              label: l10n.difficultyFieldLabel,
              value: difficulty,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _DetailField(
              label: l10n.durationLabel,
              value: '${replay.duration} ${l10n.durationUnit}',
            ),
          ),
        ],
      ),
    ];
  }

  /// Armed-at moment plus what arming it does not lock.
  List<Widget> _buildNotes(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final pending = replay.pending;
    return [
      Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.6),
          ),
        ),
        child: Text(
          l10n.replayArmedAt(formatReplayArmedAt(context, pending.armedAtUtc)),
          style: textTheme.bodySmall?.copyWith(color: scheme.onSurface),
        ),
      ),
      const SizedBox(height: 8),
      Container(
        padding: const EdgeInsets.fromLTRB(9, 7, 9, 7),
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.06),
          border: Border(left: BorderSide(color: scheme.primary, width: 2)),
          borderRadius: const BorderRadius.horizontal(
            right: Radius.circular(7),
          ),
        ),
        child: Text(
          l10n.replayPanelTrigger,
          style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ),
      const SizedBox(height: 6),
      Text(
        l10n.replayArmedStationHint,
        style: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
      ),
    ];
  }

  Widget _buildFooter(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 48,
              child: OutlinedButton.icon(
                key: const Key('replayPanelCancel'),
                onPressed: callbacks.onCancel,
                icon: const Icon(Icons.close, size: 16),
                label: Text(l10n.cancelReplay),
                style: OutlinedButton.styleFrom(
                  foregroundColor: scheme.error,
                  backgroundColor: scheme.errorContainer,
                  side: BorderSide.none,
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 48,
            child: TextButton(
              key: const Key('replayPanelCollapse'),
              onPressed: callbacks.onClose,
              style: TextButton.styleFrom(
                foregroundColor: scheme.onSurfaceVariant,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: Text(l10n.replayPanelCollapse),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailField extends StatelessWidget {
  const new({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            style: textTheme.labelSmall?.copyWith(
              fontSize: 10.5,
              letterSpacing: 0.4,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 2,
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
