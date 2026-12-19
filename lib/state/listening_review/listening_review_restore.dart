import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/listening_review/practice_run_mark_controller.dart';
import 'package:ssb_runner/state/listening_review/practice_run_store_providers.dart';

/// Clears transient mark overlays and refreshes derived views after restore.
void refreshListeningReviewAfterRestore(WidgetRef ref, AppSettings settings) {
  settings.listeningReviewMigrationCompleted = true;
  ref.read(listeningReviewRevisionProvider.notifier).bump();
  ref.read(qsoMarkOverlayProvider.notifier).reset();
}
