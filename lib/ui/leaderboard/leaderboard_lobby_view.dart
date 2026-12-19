import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/ranked/ranked_ticket.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_run_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_dialogs.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_messages.dart';

/// Signed-in lobby with consent, quota, open-ticket state and start action.
class LeaderboardLobbyView extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final account = ref.watch(leaderboardAccountControllerProvider);
    final me = account.me;
    if (me == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.leaderboardHonestyNotice,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          Text(
            l10n.leaderboardLobbyIntro,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          if (account.pendingDeletion)
            const _PendingDeletionCard()
          else
            _LobbyBody(me: me, account: account),
        ],
      ),
    );
  }
}

class _PendingDeletionCard extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final failure = ref.watch(
      leaderboardAccountControllerProvider.select((state) => state.failure),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (failure != null) ...[
          Text(
            leaderboardFailureMessage(l10n, failure),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 8),
        ],
        Text(l10n.leaderboardPendingDeletion),
        const SizedBox(height: 8),
        FilledButton(
          key: const Key('leaderboardCancelDeletionButton'),
          onPressed: () => _cancelDeletion(context, ref),
          child: Text(l10n.leaderboardCancelDeletionAction),
        ),
      ],
    );
  }
}

Future<void> _cancelDeletion(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final code = await promptLeaderboardRecoveryCode(
    context,
    title: l10n.leaderboardCancelDeletionAction,
  );
  if (code == null || code.isEmpty) {
    return;
  }
  await ref
      .read(leaderboardAccountControllerProvider.notifier)
      .cancelDeletion(recoveryCode: code);
}

class _LobbyBody extends ConsumerWidget {
  const new({required this.me, required this.account});

  final LeaderboardMe me;
  final LeaderboardAccountState account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final quota = me.quota;
    final failure = account.failure;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (failure != null) ...[
          Text(
            leaderboardFailureMessage(l10n, failure),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 8),
        ],
        const _ConsentSection(),
        const SizedBox(height: 12),
        Text(l10n.leaderboardQuotaLine(quota.remaining, quota.limit)),
        Text(
          l10n.leaderboardQuotaResets(formatLeaderboardUtcTime(quota.resetsAt)),
        ),
        const SizedBox(height: 16),
        if (me.currentTicket != null)
          _CurrentTicketCard(ticket: me.currentTicket!)
        else
          _StartSection(account: account),
      ],
    );
  }
}

class _ConsentSection extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final account = ref.watch(leaderboardAccountControllerProvider);
    if (!account.consentRequired) {
      return Text(
        l10n.leaderboardConsentAccepted(
          account.me?.consentVersion ?? kConsentVersion,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.leaderboardConsentTitle,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(l10n.leaderboardConsentBody),
        const SizedBox(height: 4),
        Text(
          l10n.leaderboardConsentRequired,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        FilledButton(
          key: const Key('leaderboardConsentButton'),
          onPressed: () => unawaited(
            ref
                .read(leaderboardAccountControllerProvider.notifier)
                .acceptConsent(),
          ),
          child: Text(l10n.leaderboardConsentAction),
        ),
      ],
    );
  }
}

class _CurrentTicketCard extends ConsumerWidget {
  const new({required this.ticket});

  final RankedTicket ticket;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (ticket.isStarted) ...[
          Text(
            l10n.leaderboardInterruptedWarning,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 8),
        ],
        FilledButton(
          key: const Key('leaderboardResumeTicketButton'),
          onPressed: () => unawaited(
            ref.read(rankedRunControllerProvider.notifier).prepare(),
          ),
          child: Text(l10n.leaderboardResumeTicketAction),
        ),
      ],
    );
  }
}

class _StartSection extends ConsumerWidget {
  const new({required this.account});

  final LeaderboardAccountState account;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final quota = account.quota!;
    final canStart = account.consentAccepted && quota.remaining > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (quota.remaining <= 0) ...[
          Text(
            l10n.leaderboardFailureQuota,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          const SizedBox(height: 4),
        ],
        FilledButton(
          key: const Key('leaderboardStartButton'),
          onPressed: canStart
              ? () => unawaited(
                  ref.read(rankedRunControllerProvider.notifier).prepare(),
                )
              : null,
          child: Text(l10n.leaderboardStartAction),
        ),
      ],
    );
  }
}
