import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/db/practice_run_list_store.dart';
import 'package:ssb_runner/state/listening_review/practice_run_list_state.dart';
import 'package:ssb_runner/state/listening_review/practice_run_store_providers.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';

class ListeningReviewCatalogNotifier
    extends AsyncNotifier<ListeningReviewCatalogState> {
  new(this.filter);

  final PracticeRunFilter filter;
  int _generation = 0;

  @override
  Future<ListeningReviewCatalogState> build() {
    final generation = ++_generation;
    return _loadFirst(generation);
  }

  Future<ListeningReviewCatalogState> _loadFirst(int generation) async {
    final store = ref.read(practiceRunListStoreProvider);
    final results = await Future.wait<Object>([
      store.queryPage(filter),
      store.countAll(),
      store.countMatching(filter),
    ]);
    final page = results[0] as PracticeRunPage;
    final all = results[1] as int;
    final matching = results[2] as int;
    if (generation != _generation || !ref.mounted) {
      return state.requireValue;
    }
    return ListeningReviewCatalogState(
      items: page.items,
      counts: (total: all, matching: matching),
      pageInfo: (
        hasMore: page.hasMore,
        loadingMore: false,
        cursor: page.cursor,
      ),
    );
  }

  /// Reloads the first page, keeping existing rows visible until the query
  /// finishes so return-from-detail scroll restoration has content to clamp.
  Future<void> reload() async {
    final generation = ++_generation;
    try {
      final next = await _loadFirst(generation);
      if (ref.mounted && generation == _generation) state = AsyncData(next);
    } on Object catch (error, stackTrace) {
      if (ref.mounted && generation == _generation) {
        state = AsyncError(error, stackTrace);
      }
    }
  }

  Future<void> loadMore() async {
    final current = state.value;
    if (current == null || !current.hasMore || current.loadingMore) {
      return;
    }
    final generation = _generation;
    state = AsyncData(
      current.copyWith(
        pageInfo: (
          hasMore: current.hasMore,
          loadingMore: true,
          cursor: current.cursor,
        ),
      ),
    );
    try {
      final page = await ref
          .read(practiceRunListStoreProvider)
          .queryPage(filter, cursor: current.cursor);
      if (!ref.mounted || generation != _generation) return;
      state = AsyncData(
        current.copyWith(
          items: [...current.items, ...page.items],
          pageInfo: (
            hasMore: page.hasMore,
            loadingMore: false,
            cursor: page.cursor,
          ),
        ),
      );
    } on Object {
      if (!ref.mounted || generation != _generation) return;
      state = AsyncData(
        current.copyWith(
          pageInfo: (
            hasMore: current.hasMore,
            loadingMore: false,
            cursor: current.cursor,
          ),
        ),
      );
    }
  }
}
