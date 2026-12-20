import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_notifier.dart';

/// Fixed bottom replay player with the synthesized PCM waveform and progress.
class ReplayPlayerBar extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(qsoVoiceReplayProvider);
    final clip = state.playback.clip;
    if (clip == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final key = state.key;
    final progress = clip.waveform.progressAt(state.position);
    return Container(
      key: const Key('replayPlayerBar'),
      height: 72,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(
        children: [
          _StopButton(onTap: ref.read(qsoVoiceReplayProvider.notifier).stop),
          const SizedBox(width: 12),
          SizedBox(
            width: 96,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  key?.call ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                Text(
                  l10n.playerReplaying,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: WaveformBars(
              peaks: clip.waveform.peaks,
              progress: progress,
              colors: (
                unplayed: scheme.primary.withValues(alpha: 0.32),
                played: scheme.primary,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            l10n.playerProgress(
              formatPlaybackTime(state.position),
              formatPlaybackTime(clip.duration),
            ),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            key: const Key('replayAgainButton'),
            onPressed: ref.read(qsoVoiceReplayProvider.notifier).restart,
            icon: const Icon(Icons.replay_rounded, size: 17),
            label: Text(l10n.playerReplayAgain),
            style: OutlinedButton.styleFrom(
              foregroundColor: scheme.primary,
              side: BorderSide(color: scheme.outlineVariant),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String formatPlaybackTime(Duration value) {
  final seconds = value.inSeconds;
  final minutes = seconds ~/ 60;
  final remainder = seconds % 60;
  return '$minutes:${remainder.toString().padLeft(2, '0')}';
}

class _StopButton extends StatelessWidget {
  const new({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: l10n.playerStop,
      child: IconButton.filled(
        onPressed: onTap,
        style: IconButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          minimumSize: const Size(42, 42),
        ),
        icon: const Icon(Icons.stop_rounded, size: 22),
      ),
    );
  }
}

class WaveformBars extends StatelessWidget {
  const new({
    super.key,
    required this.peaks,
    required this.progress,
    required this.colors,
  });

  final List<double> peaks;
  final double progress;
  final ({Color unplayed, Color played}) colors;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: CustomPaint(
        painter: _WaveformPainter(
          peaks: peaks,
          progress: progress,
          color: colors.unplayed,
          playedColor: colors.played,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  const new({
    required this.peaks,
    required this.progress,
    required this.color,
    required this.playedColor,
  });

  final List<double> peaks;
  final double progress;
  final Color color;
  final Color playedColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (peaks.isEmpty) return;
    final slot = size.width / peaks.length;
    final barWidth = math.max(1.5, slot * 0.55);
    const double minBarHeight = 2;
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (var index = 0; index < peaks.length; index++) {
      final x = slot * index + slot / 2;
      final height = math.max(minBarHeight, peaks[index] * size.height);
      paint
        ..color = index / peaks.length < progress ? playedColor : color
        ..strokeWidth = barWidth;
      canvas.drawLine(
        Offset(x, (size.height - height) / 2),
        Offset(x, (size.height + height) / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.peaks != peaks ||
      oldDelegate.color != color ||
      oldDelegate.playedColor != playedColor;
}
