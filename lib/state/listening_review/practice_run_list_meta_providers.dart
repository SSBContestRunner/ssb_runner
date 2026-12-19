import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/state/listening_review/practice_run_store_providers.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';

final FutureProvider<List<PracticeRunMonth>> practiceRunMonthsProvider =
    FutureProvider.autoDispose<List<PracticeRunMonth>>((ref) {
      ref.watch(listeningReviewRevisionProvider);
      return ref.watch(practiceRunListStoreProvider).availableMonths();
    });

final FutureProvider<PracticeRunSummary?> recentReviewableSummaryProvider =
    FutureProvider.autoDispose<PracticeRunSummary?>((ref) {
      ref.watch(listeningReviewRevisionProvider);
      return ref.watch(practiceRunDetailStoreProvider).recentReviewable();
    });
