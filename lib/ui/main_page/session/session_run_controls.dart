import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/ui/main_page/session/session_card_view.dart';
import 'package:ssb_runner/ui/main_page/session/session_end_button.dart';
import 'package:ssb_runner/ui/main_page/session/session_resume_strip.dart';
import 'package:ssb_runner/ui/main_page/session/session_run_button.dart';

/// Bottom run area: primary action, end action and the phase note.
class SessionRunSection extends StatelessWidget {
  const new({super.key, required this.view});

  final SessionCardView view;

  @override
  Widget build(BuildContext context) {
    final phase = view.status.phase;
    final arming = view.arming;

    return Column(
      key: const Key('runSection'),
      children: [
        // The resume strip replaces the primary button: the countdown and the
        // skip action are the only things the operator can do in that window.
        if (phase == ContestSessionPhase.resuming)
          const SessionResumeStrip()
        else
          SessionRunButton(
            status: view.status,
            hasPendingReplay: arming.pendingReplay != null,
            hasPendingChallenge: arming.pendingChallenge != null,
          ),
        if (phase != ContestSessionPhase.idle) ...[
          const SizedBox(height: 8),
          SessionEndButton(isPaused: phase != ContestSessionPhase.running),
        ],
        const SizedBox(height: 8),
        _RunNote(phase: phase),
      ],
    );
  }
}

class _RunNote extends StatelessWidget {
  const new({required this.phase});

  final ContestSessionPhase phase;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    final note = switch (phase) {
      ContestSessionPhase.idle => l10n.sessionIdleNote,
      ContestSessionPhase.running => l10n.sessionRunningNote,
      ContestSessionPhase.paused ||
      ContestSessionPhase.resuming => l10n.sessionPausedNote,
      ContestSessionPhase.settling => l10n.sessionSettlingNote,
    };

    return Text(
      note,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.bodySmall,
    );
  }
}
