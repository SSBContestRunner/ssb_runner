import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_run_controller.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_dialogs.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_messages.dart';

/// Unpausable running HUD with immediate answer and skip actions.
///
/// There is intentionally no pause, correction or replay control; leaving the
/// page is guarded by [confirmLeaderboardAbandon].
class LeaderboardRunActiveView extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<LeaderboardRunActiveView> createState() =>
      _LeaderboardRunActiveViewState();
}

class _LeaderboardRunActiveViewState
    extends ConsumerState<LeaderboardRunActiveView> {
  final TextEditingController _callsign = TextEditingController();
  final TextEditingController _exchange = TextEditingController();
  late final Timer _timer;
  String? _feedback;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 200), _tick);
  }

  @override
  void dispose() {
    _timer.cancel();
    _callsign.dispose();
    _exchange.dispose();
    super.dispose();
  }

  void _tick(Timer _) {
    unawaited(ref.read(rankedRunControllerProvider.notifier).handleTick());
    setState(() {});
  }

  Future<void> _submit() async {
    final result = await ref
        .read(rankedRunControllerProvider.notifier)
        .submitAnswer(_callsign.text, _exchange.text);
    if (!mounted) {
      return;
    }
    _setFeedback(_answerFeedback(result));
    if (result == RankedAnswerResult.recorded) {
      _callsign.clear();
      _exchange.clear();
    }
  }

  Future<void> _skip() async {
    final result = await ref
        .read(rankedRunControllerProvider.notifier)
        .skipQuestion();
    if (!mounted) {
      return;
    }
    _setFeedback(_skipFeedback(result));
    if (result == RankedSkipResult.served) {
      _callsign.clear();
      _exchange.clear();
    }
  }

  Future<void> _abandon() async {
    final confirmed = await confirmLeaderboardAbandon(context);
    if (!confirmed) {
      return;
    }
    await ref.read(rankedRunControllerProvider.notifier).abandon();
  }

  void _setFeedback(String? feedback) {
    setState(() => _feedback = feedback);
  }

  String? _answerFeedback(RankedAnswerResult result) {
    final l10n = AppLocalizations.of(context);
    return switch (result) {
      RankedAnswerResult.recorded => null,
      RankedAnswerResult.tooEarly => l10n.leaderboardRunTooEarly,
      RankedAnswerResult.finished => l10n.leaderboardRunFinished,
      RankedAnswerResult.notRunning => l10n.leaderboardRunNotRunning,
    };
  }

  String? _skipFeedback(RankedSkipResult result) {
    final l10n = AppLocalizations.of(context);
    return switch (result) {
      RankedSkipResult.served => null,
      RankedSkipResult.exhausted => null,
      RankedSkipResult.tooEarly => l10n.leaderboardRunTooEarly,
      RankedSkipResult.finished => l10n.leaderboardRunFinished,
      RankedSkipResult.notRunning => l10n.leaderboardRunNotRunning,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.leaderboardRunTitle,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          _buildStatus(l10n),
          const SizedBox(height: 16),
          _buildInputs(l10n),
          const SizedBox(height: 12),
          _buildButtons(l10n),
          _buildMessages(l10n),
        ],
      ),
    );
  }

  Widget _buildStatus(AppLocalizations l10n) {
    final state = ref.watch(rankedRunControllerProvider);
    final clock = ref.watch(leaderboardMonotonicClockProvider);
    final anchor = state.anchor;
    final elapsed = anchor == null ? 0 : anchor.atMsFor(clock.nowMs());
    final remaining = kDurationMs - elapsed;
    final ordinal =
        state.currentOrdinal ??
        (state.servedCount > 0 ? state.servedCount - 1 : 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            Text(
              l10n.leaderboardRunTimeLeft(formatLeaderboardDuration(remaining)),
              key: const Key('leaderboardRunTimeLeft'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(l10n.leaderboardRunQuestion(ordinal + 1)),
            Text(
              l10n.leaderboardRunCounts(state.servedCount, state.answerCount),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(l10n.leaderboardRunListening),
        const SizedBox(height: 4),
        Text(
          l10n.leaderboardRunRules,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _buildInputs(AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('leaderboardRunCallsignField'),
          controller: _callsign,
          decoration: InputDecoration(
            labelText: l10n.leaderboardRunCallsignLabel,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const Key('leaderboardRunExchangeField'),
          controller: _exchange,
          keyboardType: TextInputType.number,
          onSubmitted: (_) => unawaited(_submit()),
          decoration: InputDecoration(
            labelText: l10n.leaderboardRunExchangeLabel,
            border: const OutlineInputBorder(),
          ),
        ),
      ],
    );
  }

  Widget _buildButtons(AppLocalizations l10n) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton(
          key: const Key('leaderboardRunSubmitButton'),
          onPressed: _submit,
          child: Text(l10n.leaderboardRunSubmit),
        ),
        OutlinedButton(
          key: const Key('leaderboardRunSkipButton'),
          onPressed: _skip,
          child: Text(l10n.leaderboardRunSkip),
        ),
        OutlinedButton(
          key: const Key('leaderboardRunAbandonButton'),
          onPressed: _abandon,
          child: Text(l10n.leaderboardRunAbandon),
        ),
      ],
    );
  }

  Widget _buildMessages(AppLocalizations l10n) {
    final feedback = _feedback;
    final failure = ref.watch(
      rankedRunControllerProvider.select((state) => state.failure),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (feedback != null) ...[
          const SizedBox(height: 8),
          Text(feedback, key: const Key('leaderboardRunFeedback')),
        ],
        if (failure != null) ...[
          const SizedBox(height: 8),
          Text(
            leaderboardFailureMessage(l10n, failure),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    );
  }
}
