import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// Immutable projection of the console: the current run state plus whether the
/// Beginner-only phase hint is shown.
class _QsoConsoleSnapshot {
  const new({this.state, this.showPhaseHint = false});

  final SingleCallRunState? state;
  final bool showPhaseHint;

  bool get isRunning => state != null;
}

/// One ignored key press, numbered so repeated presses still notify listeners.
class _IgnoredShortcutState {
  const new({this.seq = 0, this.event});

  final int seq;
  final OperationEvent? event;
}

/// Exchange-input pattern of the active contest type.
final allowedExchangeRegexProvider = Provider<RegExp?>((ref) {
  return ref.watch(activeContestTypeProvider)?.allowExchangeRegex;
});

/// Key presses that were recognised but had nothing to do in the current phase
/// (today only `;`); the input area turns them into a short hint.
final ignoredShortcutProvider =
    NotifierProvider<_IgnoredShortcutNotifier, _IgnoredShortcutState>(
      _IgnoredShortcutNotifier.new,
    );

class _IgnoredShortcutNotifier extends Notifier<_IgnoredShortcutState> {
  int _seq = 0;

  @override
  _IgnoredShortcutState build() {
    final isRunning = ref.watch(isContestRunningProvider);
    final runningManager = isRunning
        ? ref.watch(contestManagerProvider).contestRunningManager
        : null;
    if (runningManager == null) {
      return const _IgnoredShortcutState();
    }

    final subscription = runningManager.ignoredShortcutStream.listen((event) {
      if (!ref.mounted) {
        return;
      }
      _seq++;
      state = _IgnoredShortcutState(seq: _seq, event: event);
    });
    ref.onDispose(() => unawaited(subscription.cancel()));
    return const _IgnoredShortcutState();
  }
}

/// App-lifetime bridge between `ContestInputHandler.inputControlStream` and the
/// mounted console.
///
/// Kept outside `qsoConsoleStateProvider`'s notifier because that notifier
/// rebuilds when a run starts; cancelling the subscription there would silently
/// break Space/F2/clear while the run is active.
final qsoInputControlProvider = NotifierProvider<_QsoInputControlNotifier, int>(
  _QsoInputControlNotifier.new,
);

class _QsoInputControlNotifier extends Notifier<int> {
  /// Set by the mounted console; null while no input area is listening.
  void Function(int)? callback;

  @override
  int build() {
    final subscription = ref
        .read(contestInputHandlerProvider)
        .inputControlStream
        .listen((value) => callback?.call(value));
    ref.onDispose(() => unawaited(subscription.cancel()));
    return 0;
  }
}

/// Console state and operations, replacing the former `QsoConsoleCubit`.
final qsoConsoleStateProvider =
    NotifierProvider<_QsoConsoleNotifier, _QsoConsoleSnapshot>(
      _QsoConsoleNotifier.new,
    );

class _QsoConsoleNotifier extends Notifier<_QsoConsoleSnapshot> {
  @override
  _QsoConsoleSnapshot build() {
    final isRunning = ref.watch(isContestRunningProvider);
    final runningManager = isRunning
        ? ref.watch(contestManagerProvider).contestRunningManager
        : null;
    if (runningManager == null) {
      return const _QsoConsoleSnapshot();
    }

    // Phase guidance is a Beginner-only crutch: at higher difficulties the
    // operator has to read the band and the state machine themselves.
    final showPhaseHint =
        runningManager.difficulty == TrainingDifficulty.beginner;
    final subscription = runningManager.stateStream.listen((runState) {
      if (ref.mounted) {
        state = _QsoConsoleSnapshot(
          state: runState,
          showPhaseHint: showPhaseHint,
        );
      }
    });
    ref.onDispose(() => unawaited(subscription.cancel()));

    // The stream only carries later transitions; seed the hint with the phase
    // the round started in.
    return _QsoConsoleSnapshot(
      state: runningManager.currentState,
      showPhaseHint: showPhaseHint,
    );
  }

  void handleOperationEvent(OperationEvent event) {
    final handler = ref
        .read(contestManagerProvider)
        .contestRunningManager
        ?.contestOperationEventHandler;
    unawaited(handler?.handleOperationEvent(event));
  }

  void onCallInput(String callsign) {
    ref.read(contestInputHandlerProvider).onCallEdit(callsign);
  }

  void onExchangeInput(String exchange) {
    ref.read(contestInputHandlerProvider).onExchangeEdit(exchange);
  }
}
