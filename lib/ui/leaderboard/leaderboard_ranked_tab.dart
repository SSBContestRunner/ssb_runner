import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_run_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_lobby_view.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_run_active.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_run_progress.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_run_result.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_signed_out_view.dart';

/// Ranked tab switching between identity, lobby and the active run flow.
class LeaderboardRankedTab extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final run = ref.watch(rankedRunControllerProvider);
    if (run.phase != RankedRunPhase.idle) {
      return _RunPhaseView(phase: run.phase);
    }
    final account = ref.watch(leaderboardAccountControllerProvider);
    if (account.me != null) {
      return const LeaderboardLobbyView();
    }
    if (account.status == LeaderboardAccountStatus.initial ||
        account.status == LeaderboardAccountStatus.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    return const LeaderboardSignedOutView();
  }
}

class _RunPhaseView extends StatelessWidget {
  const new({required this.phase});

  final RankedRunPhase phase;

  @override
  Widget build(BuildContext context) {
    if (phase == RankedRunPhase.running) {
      return const LeaderboardRunActiveView();
    }
    if (_progressPhases.contains(phase)) {
      return const LeaderboardRunProgressView();
    }
    return const LeaderboardRunResultView();
  }
}

const Set<RankedRunPhase> _progressPhases = <RankedRunPhase>{
  RankedRunPhase.preparing,
  RankedRunPhase.prechecking,
  RankedRunPhase.starting,
  RankedRunPhase.startRetry,
};
