import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show AsyncNotifierProviderFamily;
import 'package:ssb_runner/state/listening_review/practice_run_list_notifier.dart';
import 'package:ssb_runner/state/listening_review/practice_run_list_state.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';

export 'package:ssb_runner/state/listening_review/practice_run_list_state.dart';

final AsyncNotifierProviderFamily<
  ListeningReviewCatalogNotifier,
  ListeningReviewCatalogState,
  PracticeRunFilter
>
listeningReviewCatalogProvider = AsyncNotifierProvider.autoDispose
    .family<
      ListeningReviewCatalogNotifier,
      ListeningReviewCatalogState,
      PracticeRunFilter
    >(ListeningReviewCatalogNotifier.new);
