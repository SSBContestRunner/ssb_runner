part of 'qso_voice_replay_dialog.dart';

class _QsoVoiceReplayEntryRow extends ConsumerWidget {
  const new({required this.item, required this.isPlaying});

  final QsoResult item;
  final bool isPlaying;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final muted = AppDataText.style(
      context,
      fontSize: 12,
      color: scheme.onSurfaceVariant,
    );

    return Container(
      decoration: BoxDecoration(
        color: isPlaying
            ? scheme.primaryContainer.withValues(alpha: 0.42)
            : Colors.transparent,
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: qsoCellPadding + 4),
      child: Row(
        children: [
          SizedBox(
            width: 56,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.serial,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppDataText.style(
                    context,
                    fontSize: 14,
                    metrics: const AppDataTextMetrics(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(item.utc, maxLines: 1, style: muted),
              ],
            ),
          ),
          Expanded(child: _QsoVoiceReplayComparison(item: item)),
          SizedBox(
            width: 76,
            child: Center(child: _action(context, ref, l10n)),
          ),
        ],
      ),
    );
  }

  Widget _action(BuildContext context, WidgetRef ref, AppLocalizations l10n) {
    if (item.canReplay) {
      return QsoVoiceReplayButton(
        isPlaying: isPlaying,
        hitHeight: 48,
        onTap: () => ref.read(qsoVoiceReplayProvider.notifier).play(item),
      );
    }
    if (item.isLegacy) {
      return Text(
        l10n.replayUnavailable,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      );
    }
    return const SizedBox.shrink();
  }
}

class _QsoVoiceReplayComparison extends StatelessWidget {
  const new({required this.item});

  final QsoResult item;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final missingStyle = AppDataText.style(
      context,
      fontSize: 13,
      color: scheme.onSurfaceVariant,
    );

    if (item.isLegacy) {
      return FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(
          children: [
            Text(
              '${item.call.data} ${item.exchange.data}',
              style: AppDataText.style(
                context,
                fontSize: 14,
                color: scheme.onSurfaceVariant,
              ).copyWith(decoration: TextDecoration.lineThrough),
            ),
            const SizedBox(width: 8),
            Text(l10n.replayMissingCorrectValue, style: missingStyle),
          ],
        ),
      );
    }

    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Row(
        children: [
          if (item.corrections.contains('DUPE')) ...[
            _QsoVoiceReplayTag(label: 'DUPE', color: scheme.onSurfaceVariant),
            const SizedBox(width: 8),
          ],
          _QsoVoiceReplayPair(
            heard: item.call.data,
            correct: item.correctCall,
            isCorrect: item.call.isCorrect,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text('·', style: missingStyle),
          ),
          _QsoVoiceReplayPair(
            heard: item.exchange.data,
            correct: item.correctExchange,
            isCorrect: item.exchange.isCorrect,
          ),
        ],
      ),
    );
  }
}

class _QsoVoiceReplayPair extends StatelessWidget {
  const new({
    required this.heard,
    required this.correct,
    required this.isCorrect,
  });

  final String heard;
  final String correct;
  final bool isCorrect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final heardStyle = AppDataText.style(
      context,
      fontSize: 14,
      color: isCorrect ? scheme.onSurface : scheme.error,
      metrics: const AppDataTextMetrics(fontWeight: FontWeight.w500),
    ).copyWith(decoration: isCorrect ? null : TextDecoration.lineThrough);
    final correctStyle = AppDataText.style(
      context,
      fontSize: 14,
      color: scheme.onSurface,
      metrics: const AppDataTextMetrics(fontWeight: FontWeight.w600),
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(heard, style: heardStyle),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Icon(
            Icons.arrow_right_alt_rounded,
            size: 16,
            color: scheme.onSurfaceVariant,
          ),
        ),
        Text(correct, style: correctStyle),
      ],
    );
  }
}

class _QsoVoiceReplayTag extends StatelessWidget {
  const new({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        border: Border.all(color: color.withValues(alpha: 0.6)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: color, letterSpacing: 0.6),
      ),
    );
  }
}
