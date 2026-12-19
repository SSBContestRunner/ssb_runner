import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/db/practice_run_detail_store.dart';
import 'package:ssb_runner/db/practice_run_list_store.dart';
import 'package:ssb_runner/db/practice_run_mark_store.dart';
import 'package:ssb_runner/db/practice_run_settlement_store.dart';
import 'package:ssb_runner/db/practice_run_write_store.dart';
import 'package:ssb_runner/state/app_providers.dart';

final practiceRunListStoreProvider = Provider<PracticeRunListStore>(
  (ref) => PracticeRunListStore(ref.watch(appDatabaseProvider)),
);

final practiceRunDetailStoreProvider = Provider<PracticeRunDetailStore>(
  (ref) => PracticeRunDetailStore(ref.watch(appDatabaseProvider)),
);

final practiceRunWriteStoreProvider = Provider<PracticeRunWriteStore>(
  (ref) => PracticeRunWriteStore(ref.watch(appDatabaseProvider)),
);

final practiceRunMarkStoreProvider = Provider<PracticeRunMarkStore>(
  (ref) => PracticeRunMarkStore(ref.watch(appDatabaseProvider)),
);

final practiceRunSettlementStoreProvider = Provider<PracticeRunSettlementStore>(
  (ref) => PracticeRunSettlementStore(ref.watch(appDatabaseProvider)),
);

/// Bumped when catalogue-derived views must re-query after a mutation.
final listeningReviewRevisionProvider =
    NotifierProvider<_ListeningReviewRevisionNotifier, int>(
      _ListeningReviewRevisionNotifier.new,
    );

class _ListeningReviewRevisionNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state = state + 1;
}
