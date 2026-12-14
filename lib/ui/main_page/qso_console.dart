import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/qso_console_providers.dart';
import 'package:ssb_runner/ui/main_page/qso_console_action_row.dart';
import 'package:ssb_runner/ui/main_page/qso_console_input_area.dart';

class QsoConsole extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(qsoConsoleStateProvider);
    final showHint = snapshot.isRunning && snapshot.showPhaseHint;
    final scheme = Theme.of(context).colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showHint) ...[const _PhaseHintBar(), const SizedBox(height: 8)],
          const QsoConsoleInputArea(fieldHeight: 64),
          const SizedBox(height: 12),
          ExcludeFocus(
            child: QsoConsoleActionRow(
              onOperationEvent: (event) {
                ref
                    .read(qsoConsoleStateProvider.notifier)
                    .handleOperationEvent(event);
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Beginner-only hint: shows what the round is waiting for and which action
/// moves it on, so a mid-QSO phase (e.g. "he wants his serial") is never a
/// silent dead end. Higher difficulties keep this out of the UI; the transition
/// logging still records the same phase changes.
class _PhaseHintBar extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(qsoConsoleStateProvider).state;

    return Row(
      spacing: 8,
      children: [
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: scheme.tertiaryContainer,
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.mic_none_outlined,
            size: 16,
            color: scheme.onTertiaryContainer,
          ),
        ),
        Expanded(
          child: Text(
            _phaseHint(l10n, state),
            key: const Key('phase-hint'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurface),
          ),
        ),
        if (_canAbandon(state)) _AbandonRoundButton(l10n: l10n),
      ],
    );
  }
}

/// Skips the current question; the mouse path for F1.
class _AbandonRoundButton extends ConsumerWidget {
  const new({required this.l10n});

  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return TextButton(
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: Theme.of(context).textTheme.bodySmall,
      ),
      onPressed: () {
        // Same action as F1: skips the current question (F7 / AGN is what
        // replays it).
        ref
            .read(qsoConsoleStateProvider.notifier)
            .handleOperationEvent(OperationEvent.cq);
      },
      child: Text(l10n.abandonRound),
    );
  }
}

String _phaseHint(AppLocalizations l10n, SingleCallRunState? state) =>
    _spPhaseHint(l10n, state) ?? _runPhaseHint(l10n, state);

/// Search-and-pounce phases, which are hinted differently from a run.
String? _spPhaseHint(AppLocalizations l10n, SingleCallRunState? state) =>
    switch (state) {
      SpListeningCq() => l10n.phaseHintSpListening,
      SpWaitingHisExchange() => l10n.phaseHintSpHeAnswered,
      SpSigningOff() => l10n.phaseHintSpSigningOff,
      _ => null,
    };

String _runPhaseHint(AppLocalizations l10n, SingleCallRunState? state) =>
    switch (state) {
      WaitingCallCopy() => l10n.phaseHintListening,
      HeRepeatingCall() => l10n.phaseHintCallNotCopied,
      HeAskingMyExchange() => l10n.phaseHintHeWantsSerial,
      WaitingHisExchange() => l10n.phaseHintReportSent,
      SendingMyReport() => l10n.phaseHintSendingReport,
      SigningOff() => l10n.phaseHintQsoComplete,
      _ => '',
    };

bool _canAbandon(SingleCallRunState? state) {
  return switch (state) {
    // F1 in `WaitingCallCopy` now skips the whole question (F7 owns the
    // replay), so the hint button stays available while listening too.
    WaitingCallCopy() ||
    HeRepeatingCall() ||
    HeAskingMyExchange() ||
    WaitingHisExchange() ||
    SendingMyReport() => true,
    _ => false,
  };
}
