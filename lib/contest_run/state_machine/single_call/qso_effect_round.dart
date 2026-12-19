part of 'qso_effect.dart';

/// Move the caret to [target]. Replaces the historical `isOperateInput` flag.
class MoveFocus extends QsoEffect {
  new(this.target);

  final QsoFocusTarget target;
}

/// Clear both input fields and focus the callsign field.
class ClearInput extends QsoEffect;

/// Arm or cancel the 10 s listening timeout.
class UpdateRetryTimer extends QsoEffect {
  new(this.policy);

  final RetryTimerPolicy policy;
}

/// Immediately write the QSO to the database and update the score.
///
/// This is never cancelled by Esc or a new transmission generation, and it
/// never waits for any audio. A signed-off QSO can therefore never be lost,
/// even when the operator stops the session while the sign-off clip plays.
class CommitQso extends QsoEffect {
  new({
    required this.correct,
    required this.submitted,
    this.accentDir,
    this.marked = false,
  });

  /// What the operator copied, i.e. the QSO as it should be logged.
  final QsoPair correct;

  /// What was actually transmitted; it may differ from [correct].
  final QsoPair submitted;

  /// Accent spoken by the caller, saved with the QSO for voice replay.
  final String? accentDir;

  /// Star state captured when the sign-off action was generated.
  final bool marked;

  String get correctCall => correct.call;
  String get correctExchange => correct.exchange;
  String get submitCall => submitted.call;
  String get submitExchange => submitted.exchange;
}

/// Advance to the next question after signing off:
///
/// 1. draw the next question immediately and start its pre-synthesis while the
///    sign-off audio is still playing;
/// 2. dispatch `EvtRoundReplaced(nextCall)` once that audio finished, or as soon
///    as Esc stops it early.
///
/// It is never cancelled by Esc: the QSO is already logged, so the machine must
/// always leave the sign-off state instead of parking there forever.
class AdvanceAfterSignOff extends QsoEffect {
  new({required this.workedCallsign});

  final String workedCallsign;
}

/// Drop the round without logging it, then draw a fresh question.
class AbandonAndFetchNext extends QsoEffect {
  new({required this.reason, required this.abandonedState});

  final AbandonReason reason;
  final SingleCallRunState abandonedState;
}

/// The shortcut is recognised but the current phase has nothing to do with it.
class NotifyIgnoredShortcut extends QsoEffect {
  new(this.operation);

  final OperationEvent operation;
}
