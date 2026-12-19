import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/state/listening_review/practice_run_mark_controller.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/ui/listening_review/qso_mark_star_button.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_result_metrics.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_voice_replay_button.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

/// Highlight state of a [QsoRecordRow].
enum QsoRowEmphasis {
  /// Ordinary record.
  none,

  /// The newest record gets a weak primary-container highlight.
  latest,

  /// The record whose voice replay is currently playing.
  playing,
}

/// Text styles of one row, derived once per build.
typedef _QsoRowStyles = ({
  TextStyle muted,
  TextStyle call,
  TextStyle rst,
  TextStyle exchange,
  TextStyle corrections,
});

/// A single row of the QSO result table.
///
/// Long callsigns, corrections, or fallback glyphs must ellipsise instead of
/// overflowing the row.
class QsoRecordRow extends StatelessWidget {
  const new({
    super.key,
    required this.item,
    this.emphasis = QsoRowEmphasis.none,
    this.onReplay,
  });

  final QsoResult item;
  final QsoRowEmphasis emphasis;
  final VoidCallback? onReplay;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final showReplayColumn =
            constraints.maxWidth >= qsoReplayColumnMinWidth;
        return _buildRow(
          context,
          showReplayColumn: showReplayColumn,
          showReplayButton:
              showReplayColumn && item.canReplay && onReplay != null,
          showMarkColumn: constraints.maxWidth >= qsoMarkColumnMinWidth,
        );
      },
    );
  }

  Widget _buildRow(
    BuildContext context, {
    required bool showReplayColumn,
    required bool showReplayButton,
    required bool showMarkColumn,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 42,
      child: DecoratedBox(
        // Two layers keep the cells centred:
        // 1. The Stack must stay `StackFit.passthrough`. Its default loose fit
        //    would give the Row a loose height constraint, so the Row collapses
        //    to its text height and pins to the top of the 42 dp row.
        // 2. The divider must not consume layout height: Container folds a
        //    decoration's border into its padding, leaving a 41 dp content box
        //    and pushing the centred text 1 dp off the row centre. Hence
        //    SizedBox + DecoratedBox instead of Container.
        decoration: BoxDecoration(
          color: _background(scheme),
          border: Border(
            bottom: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.55),
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              Row(
                children: _cells(
                  context,
                  showReplayColumn: showReplayColumn,
                  showReplayButton: showReplayButton,
                  showMarkColumn: showMarkColumn,
                ),
              ),
              if (emphasis == QsoRowEmphasis.playing)
                Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 3,
                  child: ColoredBox(color: scheme.primary),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Color _background(ColorScheme scheme) {
    return switch (emphasis) {
      QsoRowEmphasis.playing => scheme.primaryContainer.withValues(alpha: 0.42),
      QsoRowEmphasis.latest => Color.alphaBlend(
        scheme.primaryContainer.withValues(alpha: 0.48),
        scheme.surfaceContainerLow,
      ),
      QsoRowEmphasis.none => Colors.transparent,
    };
  }

  List<Widget> _cells(
    BuildContext context, {
    required bool showReplayColumn,
    required bool showReplayButton,
    required bool showMarkColumn,
  }) {
    final styles = _stylesOf(context);
    return [
      SizedBox(width: qsoUtcColumnWidth, child: _cell(item.utc, styles.muted)),
      Expanded(
        flex: qsoCallColumnFlex.toInt(),
        child: _cell(item.call.data, styles.call),
      ),
      SizedBox(width: qsoRstColumnWidth, child: _cell(item.rst, styles.rst)),
      Expanded(
        flex: qsoExchangeColumnFlex.toInt(),
        child: _cell(item.exchange.data, styles.exchange),
      ),
      SizedBox(
        width: qsoCorrectionsColumnWidth,
        child: _cell(
          item.corrections.isEmpty ? '—' : item.corrections,
          styles.corrections,
        ),
      ),
      if (showMarkColumn)
        SizedBox(
          width: qsoMarkColumnWidth,
          child: Center(
            child: QsoMarkStarButton(
              target: QsoMarkKey(runId: item.runId, qsoId: item.id),
              appearance: (
                marked: item.isMarked,
                size: 18.0,
                hitSize: 34.0,
                semanticLabelSuffix: null,
              ),
            ),
          ),
        ),
      if (showReplayColumn)
        SizedBox(
          width: qsoReplayColumnWidth,
          child: showReplayButton
              ? Center(
                  child: QsoVoiceReplayButton(
                    isPlaying: emphasis == QsoRowEmphasis.playing,
                    onTap: onReplay!,
                  ),
                )
              : null,
        ),
    ];
  }

  _QsoRowStyles _stylesOf(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const strong = AppDataTextMetrics(
      fontWeight: FontWeight.w500,
      letterSpacing: 0.6,
    );
    return (
      muted: AppDataText.style(
        context,
        fontSize: 13,
        color: scheme.onSurfaceVariant,
      ),
      call: AppDataText.style(
        context,
        fontSize: 15,
        color: item.call.isCorrect ? scheme.onSurface : scheme.error,
        metrics: strong,
      ),
      rst: AppDataText.style(
        context,
        fontSize: 14,
        color: scheme.onSurfaceVariant,
      ),
      exchange: AppDataText.style(
        context,
        fontSize: 15,
        color: item.exchange.isCorrect ? scheme.onSurface : scheme.error,
        metrics: strong,
      ),
      corrections: AppDataText.style(
        context,
        fontSize: 13,
        color: item.corrections.isEmpty ? scheme.outline : scheme.onSurface,
        metrics: const AppDataTextMetrics(fontWeight: FontWeight.w500),
      ),
    );
  }

  Widget _cell(String text, TextStyle textStyle) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: qsoCellPadding),
      child: Text(
        text,
        style: textStyle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
