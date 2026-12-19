import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_detail_page.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_history_page.dart';

export 'package:ssb_runner/ui/listening_review/listening_review_detail_route.dart';

Future<void> openListeningReviewHistory(BuildContext context) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => const ListeningReviewHistoryPage()),
  );
}

/// From the summary dialog: prepare history underneath, then show detail.
void openListeningReviewFromSummary(
  BuildContext context, {
  required String runId,
}) {
  Navigator.of(context)
    ..push(
      MaterialPageRoute<void>(
        builder: (_) => const ListeningReviewHistoryPage(),
      ),
    )
    ..push(
      MaterialPageRoute<void>(
        builder: (_) => ListeningReviewDetailPage(
          runId: runId,
          filter: PracticeRunFilter.all,
        ),
      ),
    );
}
