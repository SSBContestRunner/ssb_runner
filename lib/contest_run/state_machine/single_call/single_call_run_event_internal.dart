part of 'single_call_run_event.dart';

// region Internal completion events

/// Our transmission finished (or the sign-off clip did).
class EvtTxCompleted extends QsoCommand {
  new({required this.kind, this.sentCall});

  final TxKind kind;

  /// Callsign actually transmitted, so a delayed completion can never be
  /// applied to a draft the operator edited in the meantime.
  final String? sentCall;
}

/// The 10 s listening timeout elapsed without any operator input.
class EvtIdleTimeout extends QsoCommand;

/// A replacement question is ready; every active state rolls into it.
class EvtRoundReplaced extends QsoCommand {
  new({
    required this.nextAnswer,
    required this.pileupAccents,
    required this.reason,
  });

  final ContestAnswer nextAnswer;
  final Map<String, String> pileupAccents;
  final RoundReplaceReason reason;
}

// endregion
