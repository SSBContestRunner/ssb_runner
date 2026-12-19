import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_run_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_close_button.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_dialogs.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_messages.dart';

/// Server-authoritative settled result with hide/unhide and share entries.
class LeaderboardSettledView extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(rankedRunControllerProvider);
    final result = state.result!;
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
          _SettledSummary(
            result: result,
            previewMismatch: state.previewMismatch,
          ),
          const SizedBox(height: 16),
          const _SettledActions(),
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

class _SettledSummary extends StatelessWidget {
  const new({required this.result, required this.previewMismatch});

  final LeaderboardRunResult result;
  final bool previewMismatch;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final quarantined =
        result.status == 'quarantined' || result.initialStatus == 'quarantined';
    final heading = quarantined
        ? l10n.leaderboardResultQuarantined
        : l10n.leaderboardResultVerified;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(heading, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Text('${l10n.leaderboardResultScore}: ${result.verifiedScore ?? 0}'),
        Text('${l10n.leaderboardResultQso}: ${result.verifiedQsoCount ?? 0}'),
        Text(
          '${l10n.leaderboardResultNormalized}: '
          '${formatLeaderboardScore(result.normalizedScore)}',
        ),
        if (previewMismatch) ...[
          const SizedBox(height: 8),
          Text(l10n.leaderboardResultRecomputed),
        ],
      ],
    );
  }
}

class _SettledActions extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(rankedRunControllerProvider);
    final runId = state.runId!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              key: const Key('leaderboardResultHideButton'),
              onPressed: () => unawaited(
                _changeVisibility(context, ref, runId: runId, hide: true),
              ),
              child: Text(l10n.leaderboardHideRun),
            ),
            OutlinedButton(
              key: const Key('leaderboardResultUnhideButton'),
              onPressed: () => unawaited(
                _changeVisibility(context, ref, runId: runId, hide: false),
              ),
              child: Text(l10n.leaderboardUnhideRun),
            ),
            OutlinedButton(
              key: const Key('leaderboardResultShareButton'),
              onPressed: () => unawaited(showLeaderboardHonestyDialog(context)),
              child: Text(l10n.leaderboardResultShare),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          l10n.leaderboardHideRunHint,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        const LeaderboardResultCloseButton(),
      ],
    );
  }
}

Future<void> _changeVisibility(
  BuildContext context,
  WidgetRef ref, {
  required String runId,
  required bool hide,
}) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final title = hide ? l10n.leaderboardHideRun : l10n.leaderboardUnhideRun;
  final code = await promptLeaderboardRecoveryCode(context, title: title);
  if (code == null || code.isEmpty) {
    return;
  }
  final account = ref.read(leaderboardAccountControllerProvider.notifier);
  final ok = hide
      ? await account.hideRun(runId, code)
      : await account.unhideRun(runId, code);
  final failure = ref.read(leaderboardAccountControllerProvider).failure;
  final message = ok
      ? l10n.leaderboardVisibilityUpdated
      : leaderboardFailureMessage(l10n, failure);
  messenger.showSnackBar(SnackBar(content: Text(message)));
}
