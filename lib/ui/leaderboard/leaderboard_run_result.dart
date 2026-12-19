import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_run_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_close_button.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_dialogs.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_messages.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_settled_view.dart';

/// Result and status view for every non-settled run phase.
class LeaderboardRunResultView extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(rankedRunControllerProvider);
    if (state.phase == RankedRunPhase.result) {
      return const LeaderboardSettledView();
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.leaderboardResultTitle,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          _NonSettledSummary(state: state),
          const SizedBox(height: 16),
          const _NonSettledActions(),
          const SizedBox(height: 16),
          Text(
            l10n.leaderboardHonestyNotice,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _NonSettledSummary extends StatelessWidget {
  const new({required this.state});

  final RankedRunState state;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final phase = state.phase;
    if (phase == RankedRunPhase.pending) {
      return Text(l10n.leaderboardPending(state.retryAfterSeconds ?? 30));
    }
    if (phase == RankedRunPhase.interrupted) {
      return Text(
        l10n.leaderboardInterruptedWarning,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      );
    }
    if (phase == RankedRunPhase.submitting) {
      return const _SubmittingSummary();
    }
    return _TerminalSummary(state: state);
  }
}

class _TerminalSummary extends StatelessWidget {
  const new({required this.state});

  final RankedRunState state;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final phase = state.phase;
    if (phase == RankedRunPhase.rejected) {
      return Text(
        l10n.leaderboardResultRejected(
          leaderboardRejectReason(l10n, state.rejectReason),
        ),
      );
    }
    if (phase == RankedRunPhase.unknown) {
      return Text(l10n.leaderboardUnknown);
    }
    if (phase == RankedRunPhase.abandoned) {
      return Text(l10n.leaderboardResultAbandoned);
    }
    if (phase == RankedRunPhase.expired) {
      return Text(l10n.leaderboardResultExpired);
    }
    return _FailureSummary(state: state);
  }
}

class _FailureSummary extends StatelessWidget {
  const new({required this.state});

  final RankedRunState state;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (state.failure?.code == 'runVoided') {
      return Text(l10n.leaderboardResultVoided);
    }
    final precheck = state.precheckFailure;
    if (precheck != null) {
      return Text(
        l10n.leaderboardPrecheckFailed(
          leaderboardPrecheckReason(l10n, precheck),
        ),
      );
    }
    return Text(leaderboardFailureMessage(l10n, state.failure));
  }
}

class _SubmittingSummary extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      children: [
        const Center(child: CircularProgressIndicator()),
        const SizedBox(height: 8),
        Text(l10n.leaderboardSubmitting, textAlign: TextAlign.center),
      ],
    );
  }
}

bool _onlyClose(RankedRunState state) {
  final phase = state.phase;
  if (phase == RankedRunPhase.rejected ||
      phase == RankedRunPhase.abandoned ||
      phase == RankedRunPhase.expired) {
    return true;
  }
  if (phase != RankedRunPhase.failed) {
    return false;
  }
  return state.precheckFailure != null || state.failure?.code == 'runVoided';
}

class _NonSettledActions extends ConsumerStatefulWidget {
  const new();

  @override
  ConsumerState<_NonSettledActions> createState() => _NonSettledActionsState();
}

class _NonSettledActionsState extends ConsumerState<_NonSettledActions> {
  bool _retryUnavailable = false;

  Future<void> _query() async {
    setState(() => _retryUnavailable = false);
    await ref.read(rankedRunControllerProvider.notifier).queryResult();
  }

  Future<void> _retry() async {
    final ok = await ref
        .read(rankedRunControllerProvider.notifier)
        .retrySubmit();
    if (!ok && mounted) {
      setState(() => _retryUnavailable = true);
    }
  }

  Future<void> _abandon() async {
    final confirmed = await confirmLeaderboardAbandon(context);
    if (!confirmed) {
      return;
    }
    await ref.read(rankedRunControllerProvider.notifier).abandon();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(rankedRunControllerProvider);
    if (_onlyClose(state)) {
      return const Align(
        alignment: Alignment.centerLeft,
        child: LeaderboardResultCloseButton(),
      );
    }
    if (state.phase == RankedRunPhase.submitting) {
      return const SizedBox.shrink();
    }
    return _buildRunActions(l10n, state);
  }

  Widget _buildRunActions(AppLocalizations l10n, RankedRunState state) {
    final phase = state.phase;
    final buttons = <Widget>[];
    if (phase == RankedRunPhase.interrupted) {
      buttons.add(
        OutlinedButton(
          key: const Key('leaderboardAbandonTicketButton'),
          onPressed: _abandon,
          child: Text(l10n.leaderboardAbandonTicketAction),
        ),
      );
    } else {
      buttons.add(
        OutlinedButton(
          key: const Key('leaderboardQueryResultButton'),
          onPressed: _query,
          child: Text(l10n.leaderboardQueryResultAction),
        ),
      );
      if (phase != RankedRunPhase.pending) {
        buttons.add(
          OutlinedButton(
            key: const Key('leaderboardRetrySubmitButton'),
            onPressed: _retry,
            child: Text(l10n.leaderboardRetrySubmitAction),
          ),
        );
      }
    }
    buttons.add(const LeaderboardResultCloseButton());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(spacing: 8, runSpacing: 8, children: buttons),
        if (_retryUnavailable) ...[
          const SizedBox(height: 8),
          Text(l10n.leaderboardRetryUnavailable),
        ],
      ],
    );
  }
}
