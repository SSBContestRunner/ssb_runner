import 'dart:async';

import 'package:drift/drift.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_effect.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_types.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/logging/app_logger.dart';

/// Who the operator is operating: the run id, its data ports and the rules.
class ContestOperationContext {
  const new({
    required this.runId,
    required this.dataManager,
    required this.contestType,
  });

  final String runId;
  final ContestDataManager dataManager;
  final ContestType contestType;
}

/// Entry point for operator input.
///
/// It captures an [InputSnapshot], turns the key into a [QsoCommand] and hands
/// it to the pure state machine strictly in arrival order. All side effects
/// come back from the transition as [QsoEffect]s and are executed by the effect
/// runner; nothing here touches audio, focus or timers.
class ContestOperationEventHandler {
  new({required this.context, required this.input, required this.onDispatch});

  final ContestOperationContext context;
  final ContestInputHandler input;

  /// Transitions the machine and returns the effects it produced.
  final List<QsoEffect>? Function(QsoCommand command) onDispatch;

  String get _contestRunId => context.runId;

  ContestType get _contestType => context.contestType;

  late final AppDatabase _appDatabase = context.dataManager.appDatabase;

  /// Serialises every command (and every internal completion event) so two
  /// fast key presses can never read the same stale state: the second one runs
  /// strictly after the first transition has been applied.
  Future<void> _tail = Future<void>.value();

  bool _isPaused = false;
  bool _disposed = false;
  Completer<void>? _resumeCompleter;

  /// Runs an operation event and reports whether it did anything.
  ///
  /// `false` means the key was recognised but the current phase has nothing to
  /// do with it; the console turns that into a short hint instead of leaving a
  /// dead key press that looks like a broken keyboard.
  Future<bool> handleOperationEvent(OperationEvent event) {
    return _enqueue(() => _handleOperationEvent(event));
  }

  /// Feeds an internal completion event back into the state machine.
  Future<void> dispatch(QsoCommand command) {
    return _enqueue(() async {
      _apply(command);
    });
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _tail = _tail.then((_) => _runQueued(action, completer));
    return completer.future;
  }

  /// Runs one queued action and reports its outcome to [completer] exactly
  /// once, so a failure can never drop a waiting caller.
  Future<void> _runQueued<T>(
    Future<T> Function() action,
    Completer<T> completer,
  ) async {
    try {
      final result = await action();
      if (!completer.isCompleted) {
        completer.complete(result);
      }
    } catch (error, stackTrace) {
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
    }
  }

  Future<bool> _handleOperationEvent(OperationEvent event) async {
    // Paused or disposed runs are frozen: report the key as handled so it never
    // reaches the "ignored shortcut" hint, and change no state.
    if (_disposed || _isPaused) {
      return true;
    }
    log.debug('operation event', tag: 'contest', fields: {'event': event.name});

    // Snapshot the fields at the instant the key is accepted: the audio, the
    // transition and the QSO finally logged all use exactly this copy.
    final snapshot = _snapshotInput();

    final command = await _commandFor(event, snapshot);

    if (_disposed || _isPaused) {
      return true;
    }

    final effects = _apply(command);
    return !(effects?.any((effect) => effect is NotifyIgnoredShortcut) ??
        false);
  }

  InputSnapshot _snapshotInput() => InputSnapshot(
    call: input.hisCall,
    exchange: input.exchange,
    editRevision: input.editRevision,
  );

  /// Converts a shortcut into the command the state machine expects.
  Future<QsoCommand> _commandFor(
    OperationEvent event,
    InputSnapshot snapshot,
  ) async {
    final plain = _plainCommand(event);
    if (plain != null) {
      return plain;
    }
    if (_needsExchange(event)) {
      return _exchangeCommand(event, snapshot, await _myExchange());
    }
    return _inputCommand(event, snapshot);
  }

  /// Shortcuts that carry no input at all.
  QsoCommand? _plainCommand(OperationEvent event) => switch (event) {
    OperationEvent.cq => CmdCq(),
    OperationEvent.nil => CmdNoCopy(),
    OperationEvent.agn => CmdAgain(),
    OperationEvent.b4 => CmdWorkedBefore(),
    OperationEvent.cancel => CmdCancel(),
    OperationEvent.wipe => CmdWipe(),
    _ => null,
  };

  bool _needsExchange(OperationEvent event) => const <OperationEvent>{
    OperationEvent.tu,
    OperationEvent.exch,
    OperationEvent.submit,
    OperationEvent.hisCallAndMyExchange,
  }.contains(event);

  /// Shortcuts that transmit our station exchange as well as the input.
  QsoCommand _exchangeCommand(
    OperationEvent event,
    InputSnapshot snapshot,
    String myExchange,
  ) => switch (event) {
    OperationEvent.tu => CmdSendTu(input: snapshot, myExchange: myExchange),
    OperationEvent.exch => CmdSendMyExchange(
      input: snapshot,
      myExchange: myExchange,
    ),
    OperationEvent.submit => CmdEnter(input: snapshot, myExchange: myExchange),
    _ => CmdSendCallAndMyExchange(input: snapshot, myExchange: myExchange),
  };

  /// Shortcuts that transmit only what the operator copied.
  QsoCommand _inputCommand(OperationEvent event, InputSnapshot snapshot) =>
      switch (event) {
        OperationEvent.hisCall => CmdSendHisCall(input: snapshot),
        _ => CmdSendMyCall(input: snapshot),
      };

  List<QsoEffect>? _apply(QsoCommand command) {
    log.debug(
      'qso command',
      tag: 'contest',
      fields: {'command': command.runtimeType.toString()},
    );
    return onDispatch(command);
  }

  /// The exchange the operator transmits for the current QSO. Contest-aware:
  /// CQ WPX serial, CQ WW/JIDX CQ zone, IARU ITU zone, ARRL power.
  Future<String> _myExchange() async {
    final done = await _appDatabase.qsoTable
        .count(
          where: (row) {
            return row.runId.equals(_contestRunId);
          },
        )
        .getSingle();

    return _contestType.buildMyExchange(done + 1);
  }

  /// Freezes the operation queue for the training pause.
  void pause() {
    if (_disposed || _isPaused) {
      return;
    }
    _isPaused = true;
    _resumeCompleter ??= Completer<void>();
  }

  void resume() {
    if (!_isPaused) {
      return;
    }
    _isPaused = false;
    _completeResumeWaiter();
  }

  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _isPaused = false;
    _completeResumeWaiter();
  }

  void _completeResumeWaiter() {
    final completer = _resumeCompleter;
    _resumeCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }
}
