import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/listening_review/qso_result_mapping.dart';

export 'package:ssb_runner/state/listening_review/qso_voice_replay_notifier.dart';
export 'package:ssb_runner/state/listening_review/qso_voice_replay_state.dart';

/// QSO rows of the current run, mapped through [qsoResultsFromRecords] with the
/// replay availability of the current session phase applied.
final qsoRecordListProvider =
    NotifierProvider<QsoRecordListNotifier, List<QsoResult>>(
      QsoRecordListNotifier.new,
    );

class QsoRecordListNotifier extends Notifier<List<QsoResult>> {
  @override
  List<QsoResult> build() {
    final runId = ref.watch(currentRunIdProvider);
    final database = ref.watch(appDatabaseProvider);

    var records = const <QsoTableData>[];
    var sessionIdle =
        ref.read(sessionPhaseProvider) == ContestSessionPhase.idle;

    ref.listen(sessionPhaseProvider, (previous, phase) {
      final idle = phase == ContestSessionPhase.idle;
      if (idle == sessionIdle) {
        return;
      }
      sessionIdle = idle;
      if (ref.mounted) {
        state = qsoResultsFromRecords(records, sessionIdle: sessionIdle);
      }
    });

    if (runId.isEmpty) {
      return const [];
    }

    final stream = database.watchQsosForRun(runId);
    final subscription = stream.listen((rows) {
      records = rows;
      if (ref.mounted) {
        state = qsoResultsFromRecords(rows, sessionIdle: sessionIdle);
      }
    });
    ref.onDispose(() => unawaited(subscription.cancel()));
    return const [];
  }
}

/// Rows that carry a correction, for the corrections drawer.
final qsoCorrectionsProvider = Provider<List<QsoResult>>((ref) {
  return ref
      .watch(qsoRecordListProvider)
      .where((qso) => qso.hasCorrection)
      .toList();
});
