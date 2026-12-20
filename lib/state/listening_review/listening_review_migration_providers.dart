import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_store_providers.dart';
import 'package:ssb_runner/training/listening_review/listening_review_migration_service.dart';

enum ListeningReviewMigrationPhase { idle, running, done, failed }

class ListeningReviewMigrationState {
  const new({
    this.phase = ListeningReviewMigrationPhase.idle,
    this.processed = 0,
    this.total = 0,
  });

  final ListeningReviewMigrationPhase phase;
  final int processed;
  final int total;

  double get fraction => total <= 0 ? 0 : processed / total;
  bool get isRunning => phase == ListeningReviewMigrationPhase.running;
}

final listeningReviewMigrationProvider =
    NotifierProvider<
      ListeningReviewMigrationNotifier,
      ListeningReviewMigrationState
    >(ListeningReviewMigrationNotifier.new);

class ListeningReviewMigrationNotifier
    extends Notifier<ListeningReviewMigrationState> {
  bool _started = false;

  @override
  ListeningReviewMigrationState build() =>
      const ListeningReviewMigrationState();

  void start() {
    if (_started) return;
    _started = true;
    unawaited(_run());
  }

  void retry() {
    _started = false;
    start();
  }

  int _lastBumped = -1;

  Future<void> _run() async {
    final settings = ref.read(appSettingsProvider);
    if (settings.listeningReviewMigrationCompleted) {
      state = const ListeningReviewMigrationState(
        phase: ListeningReviewMigrationPhase.done,
      );
      return;
    }
    state = const ListeningReviewMigrationState(
      phase: ListeningReviewMigrationPhase.running,
    );
    final service = ListeningReviewMigrationService(
      database: ref.read(appDatabaseProvider),
      settings: settings,
    );
    try {
      await service.run(onProgress: _onProgress);
      _complete();
    } on Object catch (error, stackTrace) {
      _fail(error, stackTrace);
    }
  }

  void _onProgress(ListeningReviewMigrationProgress progress) {
    if (!ref.mounted) return;
    state = ListeningReviewMigrationState(
      phase: progress.done
          ? ListeningReviewMigrationPhase.done
          : ListeningReviewMigrationPhase.running,
      processed: progress.processed,
      total: progress.total,
    );
    final due =
        progress.done ||
        (progress.total > 0 && progress.processed - _lastBumped >= 10);
    if (due) {
      _lastBumped = progress.processed;
      _bump();
    }
  }

  void _complete() {
    if (!ref.mounted) return;
    state = ListeningReviewMigrationState(
      phase: ListeningReviewMigrationPhase.done,
      processed: state.processed,
      total: state.total,
    );
    _bump();
  }

  void _fail(Object error, StackTrace stackTrace) {
    log.error(
      'listening review migration failed',
      tag: 'history.migration',
      error: CaughtError(error, stackTrace),
    );
    if (!ref.mounted) return;
    state = ListeningReviewMigrationState(
      phase: ListeningReviewMigrationPhase.failed,
      processed: state.processed,
      total: state.total,
    );
  }

  void _bump() {
    ref.read(listeningReviewRevisionProvider.notifier).bump();
  }
}
