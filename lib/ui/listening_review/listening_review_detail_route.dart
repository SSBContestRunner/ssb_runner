import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_detail_page.dart';

Future<void> openListeningReviewDetail(
  BuildContext context, {
  required String runId,
  PracticeRunFilter filter = PracticeRunFilter.all,
}) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ListeningReviewDetailPage(runId: runId, filter: filter),
    ),
  );
}
