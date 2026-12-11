// Private named parameters cannot use initializing formals, so the constructor
// assigns them explicitly.
// ignore_for_file: prefer_initializing_formals

import 'dart:async';

import 'package:drift/drift.dart';
import 'package:ssb_runner/contest_run/key_event_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_effect.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/logging/app_logger.dart';

/// Entry point for operator input.
///
/// It captures an [InputSnapshot], turns the key into a [QsoCommand] and hands
/// it to the pure state machine strictly in arrival order. All side effects
/// come back from the transition as [QsoEffect]s and are executed by the effect
/// runner; nothing here touches audio, focus or timers.
class ContestOperationEventHandler {
  final String _contestRunId;
  final ContestDataManager _contestDataManager;
  final ContestType _contestType;
  final ContestInputHandler _inputHandler;

  /// Transitions the machine and returns the effects it produced.
  final List<QsoEffect>? Function(QsoCommand command) _dispatchCommand;

  late final AppDatabase _appDatabase = _contestDataManager.appDatabase;

  ContestOperationEventHandler({
    required String contestRunId,
    required ContestDataManager contestDataManager,
    required ContestType contestType,
    required ContestInputHandler inputHandler,
    required List<QsoEffect>? Function(QsoCommand command) dispatchCommand,
  }) : _contestRunId = contestRunId,
       _contestDataManager = contestDataManager,
       _contestType = contestType,
       _inputHandler = inputHandler,
       _dispatchCommand = dispatchCommand;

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
    _tail = _tail.then((_) async {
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
    });
    return completer.future;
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
    final input = InputSnapshot(
      call: _inputHandler.hisCall,
      exchange: _inputHandler.exchange,
    );

    final QsoCommand command;
    switch (event) {
      case OperationEvent.cq:
        command = CmdCq();
        break;
      case OperationEvent.nil:
        command = CmdNoCopy();
        break;
      case OperationEvent.agn:
        command = CmdAgain();
        break;
      case OperationEvent.tu:
        command = CmdSendTu(input: input, myExchange: await _myExchange());
        break;
      case OperationEvent.myCall:
        command = CmdSendMyCall(input: input);
        break;
      case OperationEvent.hisCall:
        command = CmdSendHisCall(input: input);
        break;
      case OperationEvent.b4:
        command = CmdWorkedBefore();
        break;
      case OperationEvent.exch:
        command = CmdSendMyExchange(
          input: input,
          myExchange: await _myExchange(),
        );
        break;
      case OperationEvent.submit:
        command = CmdEnter(input: input, myExchange: await _myExchange());
        break;
      case OperationEvent.hisCallAndMyExchange:
        command = CmdSendCallAndMyExchange(
          input: input,
          myExchange: await _myExchange(),
        );
        break;
      case OperationEvent.cancel:
        command = CmdCancel();
        break;
      case OperationEvent.wipe:
        command = CmdWipe();
        break;
    }

    if (_disposed || _isPaused) {
      return true;
    }

    final effects = _apply(command);
    return !(effects?.any((effect) => effect is NotifyIgnoredShortcut) ??
        false);
  }

  List<QsoEffect>? _apply(QsoCommand command) {
    log.debug(
      'qso command',
      tag: 'contest',
      fields: {'command': command.runtimeType.toString()},
    );
    return _dispatchCommand(command);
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
