import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_run_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_dialogs.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_messages.dart';

/// Preparation, precheck and start progress shown before the first question.
class LeaderboardRunProgressView extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(rankedRunControllerProvider);
    final failure = state.failure;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.leaderboardRunTitle,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 16),
          const Center(child: CircularProgressIndicator()),
          const SizedBox(height: 12),
          Text(_progressText(l10n, state.phase), textAlign: TextAlign.center),
          if (failure != null) ...[
            const SizedBox(height: 12),
            Text(
              leaderboardFailureMessage(l10n, failure),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          if (state.phase == RankedRunPhase.startRetry) ...[
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('leaderboardRetryStartButton'),
              onPressed: () => unawaited(
                ref.read(rankedRunControllerProvider.notifier).retryStart(),
              ),
              child: Text(l10n.leaderboardRetryStartAction),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('leaderboardAbandonTicketButton'),
              onPressed: () => unawaited(_abandon(context, ref)),
              child: Text(l10n.leaderboardAbandonTicketAction),
            ),
          ],
        ],
      ),
    );
  }
}

String _progressText(AppLocalizations l10n, RankedRunPhase phase) {
  return switch (phase) {
    RankedRunPhase.prechecking => l10n.leaderboardPrechecking,
    RankedRunPhase.starting => l10n.leaderboardStarting,
    RankedRunPhase.startRetry => l10n.leaderboardStartRetry,
    _ => l10n.leaderboardPreparing,
  };
}

Future<void> _abandon(BuildContext context, WidgetRef ref) async {
  final confirmed = await confirmLeaderboardAbandon(context);
  if (!confirmed) {
    return;
  }
  await ref.read(rankedRunControllerProvider.notifier).abandon();
}
