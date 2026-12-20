import 'dart:async';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/state/listening_review/practice_run_store_providers.dart';

/// Stable identity of one QSO mark across live and historical rows.
@immutable
class QsoMarkKey {
  const new({required this.runId, required this.qsoId});

  final String runId;
  final int qsoId;

  @override
  bool operator ==(Object other) =>
      other is QsoMarkKey && other.runId == runId && other.qsoId == qsoId;

  @override
  int get hashCode => Object.hash(runId, qsoId);
}

class QsoMarkFailure {
  const new({required this.seq, required this.key});

  final int seq;
  final QsoMarkKey key;
}

final qsoMarkOverlayProvider =
    NotifierProvider<_QsoMarkController, Map<QsoMarkKey, bool>>(
      _QsoMarkController.new,
    );

/// Serialises mark writes per row with the last selection winning.
class _QsoMarkController extends Notifier<Map<QsoMarkKey, bool>> {
  final Map<QsoMarkKey, bool> _latest = <QsoMarkKey, bool>{};
  final Map<QsoMarkKey, bool> _confirmed = <QsoMarkKey, bool>{};
  final Set<QsoMarkKey> _running = <QsoMarkKey>{};
  final StreamController<QsoMarkFailure> _failures =
      StreamController<QsoMarkFailure>.broadcast();
  int _failureSeq = 0;

  Stream<QsoMarkFailure> get failures => _failures.stream;

  @override
  Map<QsoMarkKey, bool> build() {
    ref.onDispose(() {
      unawaited(_failures.close());
    });
    return const <QsoMarkKey, bool>{};
  }

  bool isMarked(QsoMarkKey key, {required bool confirmed}) =>
      state[key] ?? _confirmed[key] ?? confirmed;

  void toggle({required QsoMarkKey key, required bool confirmed}) {
    final current = isMarked(key, confirmed: confirmed);
    _confirmed.putIfAbsent(key, () => confirmed);
    final desired = !current;
    _latest[key] = desired;
    state = {...state, key: desired};
    if (_running.add(key)) {
      unawaited(_drain(key));
    }
  }

  Future<void> _drain(QsoMarkKey key) async {
    try {
      await _drainLatest(key);
    } on Object catch (error, stackTrace) {
      log.error(
        'failed to persist QSO mark',
        tag: 'history.mark',
        fields: {'runId': key.runId, 'qsoId': key.qsoId},
        error: CaughtError(error, stackTrace),
      );
      if (ref.mounted) _revert(key);
    } finally {
      _running.remove(key);
    }
  }

  Future<void> _drainLatest(QsoMarkKey key) async {
    while (true) {
      final target = _latest[key];
      if (target == null) return;
      if (!await _writeMark(key: key, marked: target)) return;
      if (_latest[key] == target) return;
    }
  }

  Future<bool> _writeMark({
    required QsoMarkKey key,
    required bool marked,
  }) async {
    final written = await ref
        .read(practiceRunMarkStoreProvider)
        .setMarked(runId: key.runId, qsoId: key.qsoId, marked: marked);
    if (!ref.mounted) return false;
    if (!written) {
      _revert(key);
      return false;
    }
    _confirmed[key] = marked;
    ref.read(listeningReviewRevisionProvider.notifier).bump();
    return true;
  }

  void _revert(QsoMarkKey key) {
    final confirmed = _confirmed[key] ?? false;
    _latest.remove(key);
    state = {...state, key: confirmed};
    _failureSeq++;
    if (!_failures.isClosed) {
      _failures.add(QsoMarkFailure(seq: _failureSeq, key: key));
    }
  }

  void reset() {
    _latest.clear();
    _confirmed.clear();
    _running.clear();
    state = const <QsoMarkKey, bool>{};
  }
}

final qsoMarkFailuresProvider = StreamProvider<QsoMarkFailure>(
  (ref) => ref.watch(qsoMarkOverlayProvider.notifier).failures,
);
