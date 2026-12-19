import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_board_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_board_state.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_board_sections.dart';

/// Public leaderboard with window selection, paging and personal rank.
class LeaderboardBoardTab extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<LeaderboardBoardTab> createState() =>
      _LeaderboardBoardTabState();
}

class _LeaderboardBoardTabState extends ConsumerState<LeaderboardBoardTab> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(
        ref.read(leaderboardBoardControllerProvider.notifier).refresh(),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(leaderboardBoardControllerProvider);
    final signedIn = ref.watch(
      leaderboardAccountControllerProvider.select(
        (account) => account.isSignedIn,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n.leaderboardRunsTitle,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              IconButton(
                key: const Key('leaderboardRefreshButton'),
                tooltip: l10n.leaderboardRefresh,
                onPressed: () => unawaited(
                  ref
                      .read(leaderboardBoardControllerProvider.notifier)
                      .refresh(),
                ),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: _windowChips(context, ref, state),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: LeaderboardMineCard(state: state, signedIn: signedIn),
              ),
              Expanded(child: LeaderboardBoardList(state: state)),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Text(
            l10n.leaderboardFooterHonesty,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }

  Widget _windowChips(
    BuildContext context,
    WidgetRef ref,
    LeaderboardBoardState state,
  ) {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final window in LeaderboardWindow.values)
          _chip(context, ref, state, window),
      ],
    );
  }

  Widget _chip(
    BuildContext context,
    WidgetRef ref,
    LeaderboardBoardState state,
    LeaderboardWindow window,
  ) {
    final l10n = AppLocalizations.of(context);
    return ChoiceChip(
      key: Key('leaderboardWindow${window.name}Chip'),
      label: Text(_windowLabel(l10n, window)),
      selected: state.window == window,
      onSelected: (_) => unawaited(
        ref
            .read(leaderboardBoardControllerProvider.notifier)
            .selectWindow(window),
      ),
    );
  }
}

String _windowLabel(AppLocalizations l10n, LeaderboardWindow window) {
  return switch (window) {
    LeaderboardWindow.all => l10n.leaderboardWindowAll,
    LeaderboardWindow.week => l10n.leaderboardWindowWeek,
    LeaderboardWindow.month => l10n.leaderboardWindowMonth,
  };
}
