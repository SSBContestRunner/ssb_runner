import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/db/practice_run_write_store.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_store_providers.dart';
import 'package:ssb_runner/training/listening_review/practice_run_models.dart';
import 'package:ssb_runner/training/session_review.dart';

typedef SettingsHistoryItem = ({
  PracticeRunEntry? entry,
  TrainingRunReview review,
});

/// Catalogue-backed history for settings, with legacy prefs as pre-migration
/// fallback so old sessions remain visible until backfill finishes.
final FutureProvider<List<SettingsHistoryItem>>
practiceRunSettingsHistoryProvider =
    FutureProvider.autoDispose<List<SettingsHistoryItem>>((ref) async {
      ref.watch(listeningReviewRevisionProvider);
      final entries = await ref
          .watch(practiceRunDetailStoreProvider)
          .recentEntries();
      final seen = <String>{};
      final items = <SettingsHistoryItem>[];
      for (final entry in entries) {
        final review = decodeStoredReview(entry.reviewJson);
        if (review == null) continue;
        seen.add(entry.summary.runId);
        items.add((entry: entry, review: review));
      }
      final settings = ref.read(appSettingsProvider);
      for (final review in settings.sessionHistory) {
        if (seen.add(review.metadata.runId)) {
          items.add((entry: null, review: review));
        }
      }
      return items;
    });

/// Exposed for providers that only need the snapshot review count.
int settingsHistoryItemCount(List<SettingsHistoryItem> items) => items.length;
