import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/common/normalize_callsign.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_round.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolved.dart';
import 'package:ssb_runner/training/session_random.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// The contract both the live generator and the replay engine satisfy.
abstract interface class AnswerSource {
  /// [requeueCallsign] is the station abandoned by F1: it returns to the pool
  /// and, in pile-up mode with another caller available, stays audible this
  /// round as a non-primary caller (never the main clip). Pool-empty cases fall
  /// back to that callsign as the main audio instead of ending the run.
  ///
  /// [workedCallsign] is the station actually worked in the just-finished QSO.
  /// In pile-up mode, that station leaves the active pile-up while unworked
  /// callers remain in the queue for the next round.
  ///
  /// [replacePileup] asks for a completely fresh pile-up batch (F1 / F8 in
  /// `WaitingCallCopy`): the whole current batch returns to the pool and a
  /// new batch is drawn first, so the next round cannot be a permutation of
  /// the one the operator just gave up on. Ignored outside pile-up mode.
  ContestAnswer generateAnswer({
    String? requeueCallsign,
    String? workedCallsign,
    bool replacePileup = false,
  });
}

/// An expected end of a finite question sequence, not a generation failure.
class AnswerSourceExhausted implements Exception {
  const new(this.reason);

  final String reason;

  @override
  String toString() => 'AnswerSourceExhausted: $reason';
}

/// What happens to an abandoned question.
///
/// Practice returns the station to the pool; ranked and challenge runs
/// discard it so the sequence stays a pure function of the pack.
enum SkipPolicy { requeue, discard }

/// The training mode and difficulty an answer sequence is generated for.
class AnswerProfile {
  const new({
    required this.mode,
    required this.difficulty,
    this.skipPolicy = SkipPolicy.requeue,
  });

  final TrainingMode mode;
  final ResolvedDifficulty difficulty;
  final SkipPolicy skipPolicy;
}

class ContestAnswerGenerator implements AnswerSource {
  new({
    required this.callsignLoader,
    required this.contestType,
    required this.profile,
    required this.random,
  });

  final CallsignLoader callsignLoader;
  final ContestType contestType;
  final AnswerProfile profile;
  final SessionRandom random;

  TrainingMode get _mode => profile.mode;

  ResolvedDifficulty get _difficulty => profile.difficulty;

  bool get _discardOnSkip => profile.skipPolicy == SkipPolicy.discard;

  late final List<String> _remainingCallsigns = callsignLoader.callSigns
      .map(normalizeCallsign)
      .where((call) => call.isNotEmpty)
      .toSet()
      .toList();

  /// Stations currently calling in pile-up mode. Unworked stations stay in the
  /// queue across rounds (keeping their exchange) until worked or abandoned.
  final List<({String callSign, String exchange})> _activePileup = [];

  @override
  ContestAnswer generateAnswer({
    String? requeueCallsign,
    String? workedCallsign,
    bool replacePileup = false,
  }) {
    final requeued = requeueCallsign == null
        ? ''
        : normalizeCallsign(requeueCallsign);
    final worked = workedCallsign == null
        ? ''
        : normalizeCallsign(workedCallsign);

    if (_mode == TrainingMode.pileup) {
      return _generatePileupAnswer(
        requeued: requeued,
        worked: worked,
        replacePileup: replacePileup,
      );
    }
    return _generateSingleAnswer(requeued);
  }

  ContestAnswer _generateSingleAnswer(String requeued) {
    // Pool exhausted but the operator just abandoned a station: keep training
    // going with it as the main audio rather than ending the sequence. It is
    // consumed this round, so it does not go back into the pool.
    if (_remainingCallsigns.isEmpty) {
      if (requeued.isEmpty || _discardOnSkip) {
        throw const AnswerSourceExhausted('callsign_pool_exhausted');
      }
      return _singleAnswer(requeued);
    }

    // Swap-remove draws targets without replacement in O(1). Retry reuses the
    // current state and never draws here. The abandoned station is not back in
    // the pool yet, so it cannot become the target of this round.
    final callSign = _drawFromPool();

    // Return the abandoned station to the pool so later rounds can draw it
    // again, unless ranked/challenge skip semantics discard it.
    if (!_discardOnSkip &&
        requeued.isNotEmpty &&
        requeued != callSign &&
        !_remainingCallsigns.contains(requeued)) {
      _remainingCallsigns.add(requeued);
    }
    return _singleAnswer(callSign);
  }

  /// A round with exactly one caller, whose exchange is generated on demand.
  ContestAnswer _singleAnswer(String callSign) {
    final exchange = _generateExchange(callSign);
    return ContestAnswer(
      callSign: callSign,
      exchange: exchange,
      pileup: PileupRound(
        callsigns: [callSign],
        exchanges: {callSign: exchange},
      ),
      mode: _mode,
    );
  }

  ContestAnswer _generatePileupAnswer({
    required String requeued,
    required String worked,
    required bool replacePileup,
  }) {
    final desiredCount = _difficulty.pileup?.mix.stations ?? 2;
    if (_discardOnSkip && (replacePileup || requeued.isNotEmpty)) {
      _discardBatch(desiredCount);
    } else if (replacePileup) {
      _replaceBatch(desiredCount);
    } else if (requeued.isNotEmpty) {
      _requeueAbandoned(requeued, desiredCount);
    } else {
      _advanceAfterWorked(worked, desiredCount);
    }

    final primary = _activePileup.first;
    return ContestAnswer(
      callSign: primary.callSign,
      exchange: primary.exchange,
      pileup: PileupRound(
        callsigns: [for (final caller in _activePileup) caller.callSign],
        exchanges: {
          for (final caller in _activePileup) caller.callSign: caller.exchange,
        },
      ),
      mode: _mode,
    );
  }

  /// Ranked/challenge skip: drop the whole active batch without returning it
  /// to the pool, then draw a fresh one.
  void _discardBatch(int desiredCount) {
    _activePileup.clear();
    _refillPileup(desiredCount);
    if (_activePileup.isEmpty) {
      throw const AnswerSourceExhausted('callsign_pool_exhausted');
    }
  }

  /// F1 / F8 in `WaitingCallCopy`: drop the whole batch and draw a fresh one.
  ///
  /// The old batch is returned to the pool only *after* the new draw, so with a
  /// normal pool the next batch can never overlap the abandoned one (repeated
  /// F1/F8 always brings a brand-new set of callers).
  void _replaceBatch(int desiredCount) {
    final abandonedBatch = List<({String callSign, String exchange})>.of(
      _activePileup,
    );
    _activePileup.clear();

    _refillPileup(desiredCount);

    for (final caller in abandonedBatch) {
      _returnToPoolIfAbsent(caller.callSign);
    }

    if (_activePileup.isEmpty) {
      _rotateAbandonedBatch(abandonedBatch);
    } else if (_activePileup.length < desiredCount) {
      // Small pool: the fresh callers drawn above stay at the front (so the
      // primary is always new); fill the remaining slots from the pool that
      // just got the abandoned batch back.
      _refillPileup(desiredCount);
    }
  }

  /// Pool completely exhausted: follow the degrade rule instead of ending the
  /// run early. Rotation keeps the primary changing.
  void _rotateAbandonedBatch(
    List<({String callSign, String exchange})> abandonedBatch,
  ) {
    if (abandonedBatch.isEmpty) {
      throw const AnswerSourceExhausted('callsign_pool_exhausted');
    }
    final rotated = abandonedBatch.length > 1
        ? [...abandonedBatch.skip(1), abandonedBatch.first]
        : abandonedBatch;
    for (final caller in rotated) {
      _removeFromPool(caller.callSign);
      _activePileup.add(caller);
    }
  }

  /// F1 / F8 during an in-flight QSO: keep the abandoned caller audible as an
  /// interferer in slot 1, but pull a brand-new primary so repeated abandons
  /// can never ping-pong between two callers.
  void _requeueAbandoned(String requeued, int desiredCount) {
    final abandoned = _takeAbandoned(requeued);
    if (_remainingCallsigns.isEmpty) {
      // Pool exhausted (tiny pool): fall back to switching the primary within
      // the current queue, or to the single-caller degrade.
      if (_activePileup.isEmpty) {
        _activePileup.add(abandoned);
      } else {
        _activePileup.insert(1, abandoned);
      }
      return;
    }

    final freshCall = _drawFromPool();
    _activePileup
      ..insert(0, (callSign: freshCall, exchange: _generateExchange(freshCall)))
      ..insert(1, abandoned);
    // Return any now-excess tail callers to the pool so the pile-up never
    // grows past `desiredCount` and no caller leaks out of circulation.
    while (_activePileup.length > desiredCount) {
      final displaced = _activePileup.removeLast();
      _returnToPoolIfAbsent(displaced.callSign);
    }
    _refillPileup(desiredCount);
  }

  /// Removes [requeued] from the active batch, or builds it from the pool.
  ({String callSign, String exchange}) _takeAbandoned(String requeued) {
    final existingIndex = _activePileup.indexWhere(
      (caller) => caller.callSign == requeued,
    );
    if (existingIndex != -1) {
      return _activePileup.removeAt(existingIndex);
    }
    _removeFromPool(requeued);
    return (callSign: requeued, exchange: _generateExchange(requeued));
  }

  /// A completed QSO consumes the worked caller and refills the batch.
  void _advanceAfterWorked(String worked, int desiredCount) {
    if (_activePileup.isNotEmpty) {
      final removeIndex = worked.isEmpty
          ? 0
          : _activePileup.indexWhere((caller) => caller.callSign == worked);
      _activePileup.removeAt(removeIndex == -1 ? 0 : removeIndex);
    }

    _refillPileup(desiredCount);

    if (_activePileup.isEmpty) {
      throw const AnswerSourceExhausted('callsign_pool_exhausted');
    }
  }

  void _refillPileup(int targetCount) {
    while (_activePileup.length < targetCount &&
        _remainingCallsigns.isNotEmpty) {
      final callSign = _drawFromPool();
      _activePileup.add((
        callSign: callSign,
        exchange: _generateExchange(callSign),
      ));
    }
  }

  String _drawFromPool() {
    final index = random.nextCallsignIndex(_remainingCallsigns.length);
    final callSign = _remainingCallsigns[index];
    _remainingCallsigns[index] = _remainingCallsigns.last;
    _remainingCallsigns.removeLast();
    return callSign;
  }

  void _removeFromPool(String callSign) {
    final index = _remainingCallsigns.indexOf(callSign);
    if (index == -1) return;
    _remainingCallsigns[index] = _remainingCallsigns.last;
    _remainingCallsigns.removeLast();
  }

  /// Returns [callSign] to the candidate pool only when it is genuinely out of
  /// circulation, keeping the pool and the active queue strictly disjoint.
  void _returnToPoolIfAbsent(String callSign) {
    if (callSign.isEmpty) return;
    if (_remainingCallsigns.contains(callSign)) return;
    if (_activePileup.any((caller) => caller.callSign == callSign)) return;
    _remainingCallsigns.add(callSign);
  }

  String _generateExchange(String callSign) {
    return contestType.exchangeManager.generateExchange(
      random,
      callerCallsign: callSign,
    );
  }
}

class ContestAnswer {
  new({
    required this.callSign,
    required this.exchange,
    required this.pileup,
    required this.mode,
  });

  final String callSign;
  final String exchange;

  /// Every caller audible this round, with its own exchange.
  final PileupRound pileup;
  final TrainingMode mode;

  List<String> get pileupCallsigns => pileup.callsigns;
  Map<String, String> get pileupExchanges => pileup.exchanges;
  bool get isSearchAndPounce => mode == TrainingMode.searchAndPounce;
}
