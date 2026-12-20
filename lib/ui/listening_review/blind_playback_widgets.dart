import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_notifier.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_state.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';
import 'package:ssb_runner/ui/listening_review/replay_player_bar.dart';

class BlindQuestionPlayback extends ConsumerWidget {
  const new({super.key, required this.state, required this.actions});

  final ({QsoResult row, String? contestId, bool revealed}) state;
  final ({VoidCallback play, VoidCallback replay}) actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final playback = ref.watch(qsoVoiceReplayProvider);
    final key = QsoVoiceReplayKey(
      runId: state.row.runId,
      qsoId: state.row.id,
      content: ReplayContent.callOnly,
      call: state.row.correctCall,
    );
    final playing = playback.key == key;
    final clip = playing ? playback.playback.clip : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PlaybackHeader(revealed: state.revealed, scheme: scheme),
        const SizedBox(height: 10),
        _WaveformPanel(clip: clip, playback: playback, scheme: scheme),
        const SizedBox(height: 6),
        _ProgressLine(clip: clip, playback: playback, scheme: scheme),
        const SizedBox(height: 10),
        _PlaybackControls(
          playing: playing,
          onPlay: actions.play,
          onReplay: actions.replay,
        ),
      ],
    );
  }
}

class _PlaybackHeader extends StatelessWidget {
  const new({required this.revealed, required this.scheme});

  final bool revealed;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Row(
      children: [
        Icon(Icons.hearing_disabled_rounded, color: scheme.primary, size: 22),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            revealed ? l10n.blindOriginalCopyLabel : l10n.blindHiddenSemantics,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

class _WaveformPanel extends StatelessWidget {
  const new({required this.clip, required this.playback, required this.scheme});

  final QsoVoiceReplayClipInfo? clip;
  final QsoVoiceReplayState playback;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Container(
      height: 54,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: clip == null
          ? Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.graphic_eq_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Text(
                  l10n.replayContentCallOnly,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            )
          : WaveformBars(
              peaks: clip!.waveform.peaks,
              progress: clip!.waveform.progressAt(playback.position),
              colors: (
                unplayed: scheme.primary.withValues(alpha: 0.28),
                played: scheme.primary,
              ),
            ),
    );
  }
}

class _ProgressLine extends StatelessWidget {
  const new({required this.clip, required this.playback, required this.scheme});

  final QsoVoiceReplayClipInfo? clip;
  final QsoVoiceReplayState playback;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final clip = this.clip;
    return Align(
      alignment: Alignment.centerRight,
      child: Text(
        clip == null
            ? ''
            : l10n.playerProgress(
                formatPlaybackTime(playback.position),
                formatPlaybackTime(clip.duration),
              ),
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: scheme.onSurfaceVariant),
      ),
    );
  }
}

class _PlaybackControls extends StatelessWidget {
  const new({
    required this.playing,
    required this.onPlay,
    required this.onReplay,
  });

  final bool playing;
  final VoidCallback onPlay;
  final VoidCallback onReplay;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Row(
      children: [
        Expanded(
          child: FilledButton.icon(
            key: const Key('blindPlayButton'),
            onPressed: onPlay,
            icon: Icon(
              playing ? Icons.stop_rounded : Icons.play_arrow_rounded,
              size: 20,
            ),
            label: Text(playing ? l10n.playerStop : l10n.blindPlay),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton.icon(
            key: const Key('blindReplayButton'),
            onPressed: onReplay,
            icon: const Icon(Icons.replay_rounded, size: 18),
            label: Text(l10n.blindReplay),
          ),
        ),
      ],
    );
  }
}
