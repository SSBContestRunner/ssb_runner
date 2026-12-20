import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/listening_review/qso_replay_plan.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_format.dart';

class DetailReplayButton extends StatelessWidget {
  const new({super.key, required this.playback, required this.onPlay});

  final ({
    QsoReplayAvailability availability,
    ReplayContent content,
    bool playing,
  })
  playback;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final available = playback.availability.availableFor(playback.content);
    final playing = playback.playing;
    final message = available
        ? (playing ? l10n.playerStop : l10n.playerPlay)
        : replayReasonLabel(
            l10n,
            playback.availability.reasonFor(playback.content),
          );
    return Tooltip(
      message: message,
      child: Semantics(
        button: true,
        enabled: available,
        label: message,
        child: InkResponse(
          onTap: available ? onPlay : null,
          radius: 22,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Center(
              child: _ReplayCircle(
                scheme: scheme,
                available: available,
                playing: playing,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ReplayCircle extends StatelessWidget {
  const new({
    required this.scheme,
    required this.available,
    required this.playing,
  });

  final ColorScheme scheme;
  final bool available;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final background = _background();
    final foreground = _foreground();
    final icon = !available
        ? Icons.volume_off_outlined
        : playing
        ? Icons.stop_rounded
        : Icons.play_arrow_rounded;
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(shape: BoxShape.circle, color: background),
      child: Icon(icon, size: 20, color: foreground),
    );
  }

  Color _background() {
    if (!available) return scheme.surfaceContainerHighest;
    if (playing) return scheme.primary;
    return scheme.primaryContainer.withValues(alpha: 0.5);
  }

  Color _foreground() {
    if (!available) return scheme.onSurfaceVariant.withValues(alpha: 0.55);
    if (playing) return scheme.onPrimary;
    return scheme.primary;
  }
}
