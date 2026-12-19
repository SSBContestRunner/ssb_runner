/// Shared value types for the single-call state machine.
///
/// These live in their own file so the command, state and effect libraries can
/// all reference them without importing each other, which used to form a
/// three-file import cycle (docs/design/quality_gates_strict.md §7).
library;

/// The operator's two input fields captured at the instant a key is accepted.
///
/// The state machine, the audio it asks for and the QSO finally logged all use
/// this one snapshot, so an edit that lands while a database lookup or an audio
/// load is in flight can never make the three disagree.
class InputSnapshot {
  const new({
    required this.call,
    required this.exchange,
    this.editRevision = 0,
    this.marked = false,
  });

  final String call;
  final String exchange;

  /// Revision of the two input fields at the instant this snapshot was taken.
  final int editRevision;

  /// Star state of the current question captured when the key was accepted.
  final bool marked;

  bool get hasCall => call.isNotEmpty;
  bool get hasExchange => exchange.isNotEmpty;

  /// True when the operator changed the callsign away from what was actually
  /// transmitted in [lastSentCall]. An empty field is never "dirty".
  bool isCallDirty(String lastSentCall) => hasCall && call != lastSentCall;
}

/// A callsign paired with its exchange: what the operator copied, or what we
/// transmitted for it.
class QsoPair {
  const new({required this.call, required this.exchange});

  final String call;
  final String exchange;
}

/// Where the caret should go after a transition.
enum QsoFocusTarget { callSign, exchange }

/// Whether the 10 s listening timeout should be running.
enum RetryTimerPolicy { arm, cancel }

/// Which transmission just finished, so the completion event can be routed.
enum TxKind { report, hisCall, signingOff, exchangeOnly }

/// Why a question is being replaced by the next one.
enum RoundReplaceReason { nextCall, abandonCq, noCopy }

/// Why the current round is being skipped. F1 (`cq`) and F8 (`nil` / `NO
/// COPY`) share the round-skipping machinery but transmit different audio.
enum AbandonReason { cq, noCopy }
