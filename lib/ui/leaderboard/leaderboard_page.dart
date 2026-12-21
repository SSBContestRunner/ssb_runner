import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_run_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_account_tab.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_board_tab.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_dialogs.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_ranked_tab.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_recovery_dialog.dart';

/// Top-level leaderboard page with ranked, board and account tabs.
class LeaderboardPage extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<LeaderboardPage> createState() => _LeaderboardPageState();
}

class _LeaderboardPageState extends ConsumerState<LeaderboardPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ref.read(leaderboardEndpointProvider) == null) {
        return;
      }
      unawaited(
        ref.read(leaderboardAccountControllerProvider.notifier).refresh(),
      );
    });
  }

  Future<void> _handleBlockedPop() async {
    final navigator = Navigator.of(context);
    final confirmed = await confirmLeaderboardAbandon(context);
    if (!confirmed) {
      return;
    }
    final abandoned = await ref
        .read(rankedRunControllerProvider.notifier)
        .abandon();
    if (abandoned) {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final endpoint = ref.watch(leaderboardEndpointProvider);
    if (endpoint == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.leaderboardTitle)),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Text(
                l10n.leaderboardFailureNotConfigured,
                key: const Key('leaderboardNotConfigured'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ),
          ),
        ),
      );
    }
    final running = ref.watch(
      rankedRunControllerProvider.select(
        (state) => state.phase == RankedRunPhase.running,
      ),
    );
    return LeaderboardRecoveryDialog(
      child: PopScope<Object?>(
        canPop: !running,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) {
            return;
          }
          unawaited(_handleBlockedPop());
        },
        child: DefaultTabController(
          length: 3,
          child: Scaffold(
            appBar: AppBar(
              title: Text(l10n.leaderboardTitle),
              bottom: TabBar(
                tabs: [
                  Tab(
                    key: const Key('leaderboardTabRanked'),
                    text: l10n.leaderboardTabRanked,
                  ),
                  Tab(
                    key: const Key('leaderboardTabBoard'),
                    text: l10n.leaderboardTabBoard,
                  ),
                  Tab(
                    key: const Key('leaderboardTabAccount'),
                    text: l10n.leaderboardTabAccount,
                  ),
                ],
              ),
            ),
            body: const TabBarView(
              children: [
                LeaderboardRankedTab(),
                LeaderboardBoardTab(),
                LeaderboardAccountTab(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
