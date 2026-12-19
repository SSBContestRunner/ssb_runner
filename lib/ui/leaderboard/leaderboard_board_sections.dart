import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_board_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_board_state.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_messages.dart';

/// Personal rank card shown above the public leaderboard list.
class LeaderboardMineCard extends StatelessWidget {
  const new({super.key, required this.state, required this.signedIn});

  final LeaderboardBoardState state;
  final bool signedIn;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (!signedIn) {
      return Text(l10n.leaderboardMineSignIn);
    }
    final failure = state.mineFailure;
    if (failure != null) {
      return Text(leaderboardFailureMessage(l10n, failure));
    }
    final mine = state.mine;
    if (mine == null) {
      return const SizedBox.shrink();
    }
    final heading = Text(
      l10n.leaderboardMineTitle,
      style: Theme.of(context).textTheme.titleMedium,
    );
    if (!mine.ranked) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading,
          const SizedBox(height: 4),
          Text(l10n.leaderboardMineUnranked),
        ],
      );
    }
    final stats = l10n.leaderboardBoardEntryStats(
      formatLeaderboardScore(mine.boardScore),
      '${mine.bestQso ?? '-'}',
      formatLeaderboardScore(mine.bestRate),
      formatLeaderboardUtcDate(mine.bestEndedAt),
      mine.runCount,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        heading,
        const SizedBox(height: 4),
        Text(
          l10n.leaderboardMineRanked(mine.rank ?? 0, mine.total, mine.runCount),
        ),
        Text(stats, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }
}

/// Paginated public leaderboard list with loading, error and empty states.
class LeaderboardBoardList extends ConsumerWidget {
  const new({super.key, required this.state});

  final LeaderboardBoardState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    if (state.status == LeaderboardBoardStatus.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.status == LeaderboardBoardStatus.error) {
      return _BoardError(failure: state.failure);
    }
    if (state.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(l10n.leaderboardEmpty),
        ),
      );
    }
    final entries = state.entries;
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      itemCount: entries.length + 1,
      itemBuilder: (context, index) {
        if (index < entries.length) {
          return _BoardRow(entry: entries[index]);
        }
        return _BoardFooter(state: state);
      },
    );
  }
}

class _BoardError extends ConsumerWidget {
  const new({required this.failure});

  final LeaderboardOperationFailure? failure;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.leaderboardErrorLoad,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 4),
          Text(leaderboardFailureMessage(l10n, failure)),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('leaderboardBoardRetryButton'),
            onPressed: () => unawaited(
              ref.read(leaderboardBoardControllerProvider.notifier).refresh(),
            ),
            child: Text(l10n.leaderboardRefresh),
          ),
        ],
      ),
    );
  }
}

class _BoardFooter extends ConsumerWidget {
  const new({required this.state});

  final LeaderboardBoardState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    if (state.status == LeaderboardBoardStatus.loadingMore) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (state.hasMore) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: OutlinedButton(
            key: const Key('leaderboardLoadMoreButton'),
            onPressed: () => unawaited(
              ref.read(leaderboardBoardControllerProvider.notifier).loadMore(),
            ),
            child: Text(l10n.leaderboardLoadMore),
          ),
        ),
      );
    }
    return const SizedBox(height: 8);
  }
}

class _BoardRow extends StatelessWidget {
  const new({required this.entry});

  final LeaderboardEntry entry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final callsign = entry.callsign;
    final continent = entry.continent;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(l10n.leaderboardBoardRank(entry.rank)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  callsign ?? l10n.leaderboardAnonymous,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (callsign != null) ...[
                const SizedBox(width: 8),
                Text(
                  entry.callsignVerified
                      ? l10n.leaderboardVerifiedBadge
                      : l10n.leaderboardUnverifiedBadge,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          ),
          const SizedBox(height: 2),
          Wrap(
            spacing: 12,
            children: [
              if (continent != null)
                Text(continent, style: Theme.of(context).textTheme.bodySmall),
              Text(
                l10n.leaderboardBoardEntryStats(
                  formatLeaderboardScore(entry.boardScore),
                  '${entry.bestQso ?? '-'}',
                  formatLeaderboardScore(entry.bestRate),
                  formatLeaderboardUtcDate(entry.bestEndedAt),
                  entry.runCount,
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
