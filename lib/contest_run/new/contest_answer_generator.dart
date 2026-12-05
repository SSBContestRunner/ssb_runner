import 'dart:math';

import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/common/normalize_callsign.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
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
  ContestAnswer generateAnswer({
    String? requeueCallsign,
    String? workedCallsign,
  });
}

/// An expected end of a finite question sequence, not a generation failure.
class AnswerSourceExhausted implements Exception {
  const AnswerSourceExhausted(this.reason);

  final String reason;

  @override
  String toString() => 'AnswerSourceExhausted: $reason';
}

class ContestAnswerGenerator implements AnswerSource {
  final CallsignLoader _callsignLoader;
  final ContestType _contestType;
  final TrainingMode _mode;
  final TrainingDifficulty _difficulty;
  final SessionRandom _random;
  late final List<String> _remainingCallsigns = _callsignLoader.callSigns
      .map(normalizeCallsign)
      .where((call) => call.isNotEmpty)
      .toSet()
      .toList();

  /// Stations currently calling in pile-up mode. Unworked stations stay in the
  /// queue across rounds (keeping their exchange) until worked or abandoned.
  final List<({String callSign, String exchange})> _activePileup = [];

  ContestAnswerGenerator({
    required this._callsignLoader,
    required this._contestType,
    required this._mode,
    required this._difficulty,
    required this._random,
  });

  @override
  ContestAnswer generateAnswer({
    String? requeueCallsign,
    String? workedCallsign,
  }) {
    final requeued = requeueCallsign == null
        ? ''
        : normalizeCallsign(requeueCallsign);
    final worked = workedCallsign == null
        ? ''
        : normalizeCallsign(workedCallsign);

    if (_mode == TrainingMode.pileup) {
      return _generatePileupAnswer(requeued: requeued, worked: worked);
    }

    // Pool exhausted but the operator just abandoned a station: keep training
    // going with it as the main audio rather than ending the sequence. It is
    // consumed this round, so it does not go back into the pool.
    if (_remainingCallsigns.isEmpty) {
      if (requeued.isEmpty) {
        throw const AnswerSourceExhausted('callsign_pool_exhausted');
      }
      final exchange = _generateExchange(requeued);
      return ContestAnswer(
        callSign: requeued,
        exchange: exchange,
        pileupCallsigns: [requeued],
        pileupExchanges: {requeued: exchange},
        mode: _mode,
      );
    }

    // Swap-remove draws targets without replacement in O(1). Retry reuses the
    // current state and never draws here. The abandoned station is not back in
    // the pool yet, so it cannot become the target of this round.
    final callSign = _drawFromPool();
    final exchange = _generateExchange(callSign);

    // Return the abandoned station to the pool so later rounds can draw it
    // again.
    if (requeued.isNotEmpty &&
        requeued != callSign &&
        !_remainingCallsigns.contains(requeued)) {
      _remainingCallsigns.add(requeued);
    }

    return ContestAnswer(
      callSign: callSign,
      exchange: exchange,
      pileupCallsigns: [callSign],
      pileupExchanges: {callSign: exchange},
      mode: _mode,
    );
  }

  ContestAnswer _generatePileupAnswer({
    required String requeued,
    required String worked,
  }) {
    final desiredCount = max(2, _difficulty.pileupCallers + 1);

    if (requeued.isNotEmpty) {
      // F1 abandon: move the abandoned caller off the primary slot so another
      // caller leads, while keeping the abandoned station audible in slot 1.
      ({String callSign, String exchange})? abandoned;
      final existingIndex = _activePileup.indexWhere(
        (caller) => caller.callSign == requeued,
      );
      if (existingIndex != -1) {
        abandoned = _activePileup.removeAt(existingIndex);
      } else {
        _removeFromPool(requeued);
        abandoned = (callSign: requeued, exchange: _generateExchange(requeued));
      }

      _refillPileup(desiredCount - 1);

      if (_activePileup.isEmpty) {
        _activePileup.add(abandoned);
      } else {
        _activePileup.insert(1, abandoned);
      }
    } else {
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

    final primary = _activePileup.first;
    return ContestAnswer(
      callSign: primary.callSign,
      exchange: primary.exchange,
      pileupCallsigns: [for (final caller in _activePileup) caller.callSign],
      pileupExchanges: {
        for (final caller in _activePileup) caller.callSign: caller.exchange,
      },
      mode: _mode,
    );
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
    final index = _random.nextCallsignIndex(_remainingCallsigns.length);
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

  String _generateExchange(String callSign) {
    return _contestType.exchangeManager.generateExchange(
      _random,
      callerCallsign: callSign,
    );
  }
}

class ContestAnswer {
  final String callSign;
  final String exchange;
  final List<String> pileupCallsigns;

  /// Exchange for every caller in [pileupCallsigns] so working a non-primary
  /// caller uses its own serial/zone. Empty on legacy recorded replays, which
  /// fall back to only allowing the primary caller to be worked.
  final Map<String, String> pileupExchanges;
  final TrainingMode mode;
  bool get isSearchAndPounce => mode == TrainingMode.searchAndPounce;

  ContestAnswer({
    required this.callSign,
    required this.exchange,
    required this.pileupCallsigns,
    this.pileupExchanges = const {},
    required this.mode,
  });
}
