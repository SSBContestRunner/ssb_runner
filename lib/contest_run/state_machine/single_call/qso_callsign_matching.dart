import 'package:ssb_runner/common/callsign_parts.dart';
import 'package:ssb_runner/contest_run/pileup_matcher.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_machine_types.dart';
import 'package:ssb_runner/logging/app_logger.dart';

/// One selection decision together with the scope and rule information the
/// diagnostic event needs, so the log never recomputes a match.
class CallsignSelection {
  const new({
    required this.match,
    required this.scope,
    required this.candidates,
    required this.searchOrder,
  });

  final PileupMatchResult match;

  /// `full` for the whole switchable pile-up, `subset` for a narrowed replay.
  final String scope;

  /// The callers actually searched in [scope].
  final List<String> candidates;

  /// Scopes searched in order, e.g. `[subset, full]`.
  final List<String> searchOrder;
}

/// Records the decision one key press made. A single-station round keeps the
/// legacy correction path, so it logs nothing.
class CallerMatchLog {
  const new({
    required this.question,
    required this.phase,
    required this.operation,
    required this.multi,
  });

  final int question;
  final String phase;
  final String operation;
  final bool multi;

  /// Logs the decision [selection] made for [input].
  void record(
    CallsignSelection selection,
    String input,
    String action, {
    CallerTarget? target,
  }) {
    if (!multi) {
      return;
    }
    final (String result, List<String> hits, Map<String, String> hitBases) =
        _describe(selection.match);
    log.debug(
      'caller selection',
      tag: 'contest.match',
      fields: {
        'question': question,
        'phase': phase,
        'operation': operation,
        'input': input.trim().toUpperCase(),
        'scope': selection.scope,
        'candidates': selection.candidates,
        'basis': hitBases,
        'result': result,
        'hits': hits,
        if (selection.searchOrder.length > 1)
          'searchOrder': selection.searchOrder,
        'targetCall': target?.call,
        'exchange': target?.exchange,
        'accent': target?.accentDir,
        'action': action,
      },
    );
  }

  /// Splits a match into the result name, its hits and the rule per hit.
  static (String, List<String>, Map<String, String>) _describe(
    PileupMatchResult match,
  ) => switch (match) {
    PileupMatchExact(:final callsign, :final basis) => (
      'exact',
      [callsign],
      {callsign: basis},
    ),
    PileupMatchPartial(:final callsign, :final basis) => (
      'partial',
      [callsign],
      {callsign: basis},
    ),
    PileupMatchAmbiguous(:final candidates, :final bases) => (
      'ambiguous',
      candidates,
      bases,
    ),
    PileupMatchNone() => ('none', const <String>[], const <String, String>{}),
  };
}

/// A selection decision together with the logger that reports it.
class MatchDecision {
  const new(this.selection, this.log);

  final CallsignSelection selection;
  final CallerMatchLog log;

  /// Records [action] for [input] when this round is a real pile-up.
  void record(String input, String action, {CallerTarget? target}) =>
      log.record(selection, input, action, target: target);
}

/// True when the round originally had at least two audible callers, including
/// a primary that is missing from the recorded list. A legacy replay whose
/// competitors lack an exchange still counts as a pile-up.
bool isMultiCallerScene(SingleCallRunState state) {
  final (pileupCallsigns, currentCallAnswer) = switch (state) {
    WaitingCallCopy s => (s.pileupCallsigns, s.currentCallAnswer),
    HeRepeatingCall s => (s.pileupCallsigns, s.currentCallAnswer),
    _ => (const <String>[], ''),
  };
  final audible = <String>{};
  for (final call in pileupCallsigns) {
    final full = parseCallsignParts(call).full;
    if (full.isNotEmpty) {
      audible.add(full);
    }
  }
  final primary = parseCallsignParts(currentCallAnswer).full;
  if (primary.isNotEmpty) {
    audible.add(primary);
  }
  return audible.length > 1;
}

/// Exact full callsigns always win across every selectable caller, even when a
/// narrowed subset is active, so the operator can name an outside caller.
/// Other input prefers the narrowed subset and only falls back to the full
/// pile-up when the subset has no hit.
CallsignSelection selectWaitingCallsign(
  WaitingCallCopy state,
  String submit, {
  required bool multi,
}) {
  final fullCandidates = state.switchablePileupCallsigns;
  final fullMatch = matchPileupCallsign(
    submit: submit,
    pileupCallsigns: fullCandidates,
    primaryCallsign: state.currentCallAnswer,
    scope: PileupScope(isMultiStation: multi),
  );
  if (fullMatch is PileupMatchExact) {
    return CallsignSelection(
      match: fullMatch,
      scope: 'full',
      candidates: fullCandidates,
      searchOrder: const ['full'],
    );
  }

  final narrowed = state.narrowedCallsigns;
  if (narrowed == null || narrowed.isEmpty) {
    return CallsignSelection(
      match: fullMatch,
      scope: 'full',
      candidates: fullCandidates,
      searchOrder: const ['full'],
    );
  }

  final subsetPrimary = narrowed.contains(state.currentCallAnswer)
      ? state.currentCallAnswer
      : narrowed.first;
  final subsetMatch = matchPileupCallsign(
    submit: submit,
    pileupCallsigns: narrowed,
    primaryCallsign: subsetPrimary,
    scope: PileupScope(isMultiStation: multi, isNarrowedSubset: true),
  );
  if (subsetMatch is! PileupMatchNone) {
    return CallsignSelection(
      match: subsetMatch,
      scope: 'subset',
      candidates: narrowed,
      searchOrder: const ['subset'],
    );
  }
  return CallsignSelection(
    match: fullMatch,
    scope: 'full',
    candidates: fullCandidates,
    searchOrder: const ['subset', 'full'],
  );
}

CallsignSelection selectRepeatingCallsign(
  HeRepeatingCall state,
  String submit, {
  required bool multi,
}) {
  final candidates = state.switchablePileupCallsigns;
  return CallsignSelection(
    match: matchPileupCallsign(
      submit: submit,
      pileupCallsigns: candidates,
      primaryCallsign: state.currentCallAnswer,
      scope: PileupScope(isMultiStation: multi),
    ),
    scope: 'full',
    candidates: candidates,
    searchOrder: const ['full'],
  );
}

/// The caller [callsign] of [state] with its exchange and locked voice.
CallerTarget waitingTarget(WaitingCallCopy state, String callsign) {
  return CallerTarget(
    call: callsign,
    exchange: state.exchangeFor(callsign),
    accentDir: state.pileupAccents[callsign],
  );
}

CallerTarget repeatingTarget(HeRepeatingCall state, String callsign) {
  return CallerTarget(
    call: callsign,
    exchange: state.exchangeFor(callsign),
    accentDir: resolveRepeatAccent(state, callsign),
  );
}

/// The voice of [targetCall] in a repeat phase: its locked voice, or the one
/// the primary caller was heard with.
String? resolveRepeatAccent(HeRepeatingCall state, String targetCall) {
  return state.pileupAccents[targetCall] ??
      (targetCall == state.currentCallAnswer ? state.accentDir : null);
}
