import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/ui/main_page/session/session_card_view.dart';
import 'package:ssb_runner/ui/main_page/session/session_header.dart';
import 'package:ssb_runner/ui/main_page/session/session_run_controls.dart';
import 'package:ssb_runner/ui/main_page/session/session_stats.dart';
import 'package:ssb_runner/ui/main_page/session/session_timer_blocks.dart';

/// Session card frame; derives one [SessionCardView] for all of its children.
class SessionCardBody extends StatelessWidget {
  const new({super.key, required this.phase});

  final ContestSessionPhase phase;

  @override
  Widget build(BuildContext context) {
    return Consumer(
      builder: (context, ref, _) {
        final view = SessionCardView.derive(ref: ref, phase: phase);
        final scheme = Theme.of(context).colorScheme;
        final hasChallenge = view.arming.activeChallenge != null;

        return Container(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              SessionHeader(view: view),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    20,
                    0,
                    20,
                    hasChallenge ? 4 : 16,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SessionTimerBlock(totalDuration: view.totalDuration),
                      const SizedBox(height: 10),
                      SessionProgressBlock(totalDuration: view.totalDuration),
                      SizedBox(height: hasChallenge ? 8 : 14),
                      SessionStatsBlock(
                        activeTarget: view.arming.activeChallenge?.target,
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
                child: SessionRunSection(view: view),
              ),
            ],
          ),
        );
      },
    );
  }
}
