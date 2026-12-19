import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/listening_review/practice_run_mark_controller.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_notifier.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_state.dart';
import 'package:ssb_runner/training/listening_review/qso_replay_plan.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';
import 'package:ssb_runner/ui/listening_review/detail_replay_button.dart';
import 'package:ssb_runner/ui/listening_review/qso_mark_star_button.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

part 'detail_qso_table_header.dart';

class DetailQsoTable extends StatelessWidget {
  const new({
    super.key,
    required this.rows,
    required this.playback,
    required this.onPlay,
  });

  final List<QsoResult> rows;
  final ({ReplayContent content, String? contestId}) playback;
  final ValueChanged<QsoResult> onPlay;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth < 820 ? 820.0 : constraints.maxWidth;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            height: constraints.maxHeight,
            child: Column(
              children: [
                const _DetailTableHeader(),
                Expanded(
                  child: ListView.builder(
                    key: const Key('detailQsoList'),
                    itemCount: rows.length,
                    itemBuilder: (context, index) {
                      final row = rows[index];
                      return _DetailQsoRow(
                        row: row,
                        playback: playback,
                        onPlay: () => onPlay(row),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DetailQsoRow extends ConsumerWidget {
  const new({required this.row, required this.playback, required this.onPlay});

  final QsoResult row;
  final ({ReplayContent content, String? contestId}) playback;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final playingState = ref.watch(qsoVoiceReplayProvider);
    final availability = qsoReplayAvailability(
      row,
      contestId: playback.contestId,
    );
    final key = QsoVoiceReplayKey(
      runId: row.runId,
      qsoId: row.id,
      content: playback.content,
      call: row.correctCall,
    );
    final playing = playingState.key == key;
    return Container(
      key: Key('detailRow_${row.id}'),
      height: 48,
      decoration: BoxDecoration(
        color: playing
            ? scheme.primaryContainer.withValues(alpha: 0.38)
            : Colors.transparent,
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: _cells(context, scheme, availability, playing: playing),
      ),
    );
  }

  List<Widget> _cells(
    BuildContext context,
    ColorScheme scheme,
    QsoReplayAvailability availability, {
    required bool playing,
  }) {
    final muted = AppDataText.style(
      context,
      fontSize: 13,
      color: scheme.onSurfaceVariant,
    );
    return [
      SizedBox(
        width: 40,
        child: Align(
          alignment: Alignment.centerLeft,
          child: QsoMarkStarButton(
            target: QsoMarkKey(runId: row.runId, qsoId: row.id),
            appearance: (
              marked: row.isMarked,
              size: 20.0,
              hitSize: 36.0,
              semanticLabelSuffix: row.correctCall,
            ),
          ),
        ),
      ),
      SizedBox(width: 72, child: Text(row.utc, style: muted)),
      Expanded(flex: 16, child: _heardCell(context)),
      Expanded(flex: 16, child: _correctCallCell(context, scheme)),
      Expanded(flex: 15, child: _exchangeCell(context)),
      SizedBox(width: 112, child: _resultCell(context)),
      SizedBox(
        width: 54,
        child: Center(
          child: DetailReplayButton(
            playback: (
              availability: availability,
              content: playback.content,
              playing: playing,
            ),
            onPlay: onPlay,
          ),
        ),
      ),
    ];
  }

  Widget _correctCallCell(BuildContext context, ColorScheme scheme) => Text(
    row.correctCall,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: AppDataText.style(
      context,
      fontSize: 15,
      color: row.call.isCorrect ? scheme.onSurface : scheme.primary,
      metrics: const AppDataTextMetrics(
        fontWeight: FontWeight.w600,
        letterSpacing: 0.5,
      ),
    ),
  );

  Widget _heardCell(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final wrong = !row.call.isCorrect;
    return Text(
      row.call.data,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppDataText.style(
        context,
        fontSize: 15,
        color: wrong ? scheme.error : scheme.onSurface,
        metrics: const AppDataTextMetrics(fontWeight: FontWeight.w600),
      ).copyWith(decoration: wrong ? TextDecoration.lineThrough : null),
    );
  }

  Widget _exchangeCell(BuildContext context) {
    if (!row.exchange.isCorrect) {
      return Text(
        '${row.exchange.data} → ${row.correctExchange}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppDataText.style(
          context,
          fontSize: 14,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      );
    }
    return Text(
      row.exchange.data,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppDataText.style(context, fontSize: 14),
    );
  }

  Widget _resultCell(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final callWrong = !row.call.isCorrect;
    final exchangeWrong = !row.exchange.isCorrect;
    final hasError = callWrong || exchangeWrong;
    final parts = <String>[
      if (callWrong) l10n.detailResultCallError,
      if (exchangeWrong) l10n.detailResultExchangeError,
    ];
    final text = parts.isEmpty ? l10n.detailResultCorrect : parts.join(' · ');
    final color = hasError ? scheme.error : scheme.primary;
    return Row(
      children: [
        Icon(
          hasError ? Icons.error_outline_rounded : Icons.check_rounded,
          size: 15,
          color: color,
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Tooltip(
            message: text,
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: color, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }
}
