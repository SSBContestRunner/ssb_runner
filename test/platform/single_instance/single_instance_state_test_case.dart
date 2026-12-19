import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/single_instance/single_instance_state.dart';

void main() {
  group('SingleInstanceState', () {
    test('only idle allows a takeover', () {
      final allowed = SingleInstanceState.values
          .where((state) => state.allowsTakeover)
          .toList();
      expect(allowed, <SingleInstanceState>[SingleInstanceState.idle]);
    });

    test('wire names stay stable for the coordinator in web/index.html', () {
      expect(
        <String>[for (final state in SingleInstanceState.values) state.name],
        <String>[
          'starting',
          'idle',
          'training',
          'paused',
          'saving',
          'importing',
          'failed',
        ],
      );
    });
  });

  group('SingleInstanceStateTracker', () {
    late List<SingleInstanceState> published;

    SingleInstanceStateTracker build({Duration? savingGrace}) {
      published = <SingleInstanceState>[];
      return SingleInstanceStateTracker(
        publish: published.add,
        savingGrace: savingGrace ?? const Duration(seconds: 3),
      );
    }

    test('starts as starting and publishes only real changes', () {
      final tracker = build();
      addTearDown(tracker.dispose);

      expect(tracker.state, SingleInstanceState.starting);
      expect(published, isEmpty);

      tracker
        ..markIdle()
        ..markIdle();
      expect(published, <SingleInstanceState>[SingleInstanceState.idle]);
    });

    test('a finished run stays saving until the grace period expires', () {
      fakeAsync((async) {
        final tracker = build()..markTraining();
        expect(tracker.state.allowsTakeover, isFalse);

        tracker.markRunEnded();
        expect(tracker.state, SingleInstanceState.saving);
        expect(tracker.state.allowsTakeover, isFalse);

        async.elapse(const Duration(seconds: 2));
        expect(tracker.state, SingleInstanceState.saving);

        async.elapse(const Duration(seconds: 2));
        expect(tracker.state, SingleInstanceState.idle);
        expect(published, <SingleInstanceState>[
          SingleInstanceState.training,
          SingleInstanceState.saving,
          SingleInstanceState.idle,
        ]);
        tracker.dispose();
      });
    });

    test('the saved review shortens the saving window', () {
      fakeAsync((async) {
        final tracker = build()
          ..markPaused()
          ..markRunEnded()
          ..markReviewSaved();

        expect(tracker.state, SingleInstanceState.idle);
        async.elapse(const Duration(seconds: 10));
        expect(tracker.state, SingleInstanceState.idle);
        expect(published, <SingleInstanceState>[
          SingleInstanceState.paused,
          SingleInstanceState.saving,
          SingleInstanceState.idle,
        ]);
        tracker.dispose();
      });
    });

    test('a review outside the saving window is ignored', () {
      final tracker = build();
      addTearDown(tracker.dispose);

      tracker
        ..markIdle()
        ..markReviewSaved();
      expect(published, <SingleInstanceState>[SingleInstanceState.idle]);
    });

    test('pausing keeps the takeover blocked', () {
      final tracker = build();
      addTearDown(tracker.dispose);

      tracker
        ..markTraining()
        ..markPaused();
      expect(tracker.state, SingleInstanceState.paused);
      expect(tracker.state.allowsTakeover, isFalse);
    });

    test('failure is reported until the page is reloaded', () {
      final tracker = build();
      addTearDown(tracker.dispose);

      tracker
        ..markStarting()
        ..markFailed();
      expect(tracker.state, SingleInstanceState.failed);
      expect(tracker.state.allowsTakeover, isFalse);
    });

    test('dispose cancels the pending idle transition', () {
      fakeAsync((async) {
        final tracker = build()
          ..markRunEnded()
          ..dispose();

        async.elapse(const Duration(seconds: 10));
        expect(tracker.state, SingleInstanceState.saving);
      });
    });

    test('a restore blocks a takeover until it finishes', () {
      final tracker = build()..markIdle();
      addTearDown(tracker.dispose);

      tracker.markImporting();
      expect(tracker.state, SingleInstanceState.importing);
      expect(tracker.state.allowsTakeover, isFalse);

      tracker.markImportFinished();
      expect(tracker.state, SingleInstanceState.idle);
      expect(published, <SingleInstanceState>[
        SingleInstanceState.idle,
        SingleInstanceState.importing,
        SingleInstanceState.idle,
      ]);
    });

    test('nested imports restore the state once', () {
      final tracker = build()..markIdle();
      addTearDown(tracker.dispose);

      tracker
        ..markImporting()
        ..markImporting()
        ..markImportFinished();
      expect(tracker.state, SingleInstanceState.importing);

      tracker.markImportFinished();
      expect(tracker.state, SingleInstanceState.idle);
    });

    test('an import cannot hide a run that started meanwhile', () {
      final tracker = build()..markIdle();
      addTearDown(tracker.dispose);

      tracker
        ..markImporting()
        ..markTraining()
        ..markImportFinished();
      expect(tracker.state, SingleInstanceState.training);
    });

    test('an unmatched import end is ignored', () {
      final tracker = build()..markIdle();
      addTearDown(tracker.dispose);

      tracker.markImportFinished();
      expect(tracker.state, SingleInstanceState.idle);
    });

    test('an import clears a pending save window', () {
      fakeAsync((async) {
        final tracker = build()
          ..markRunEnded()
          ..markImporting();

        expect(tracker.state, SingleInstanceState.importing);
        async.elapse(const Duration(seconds: 10));
        expect(tracker.state, SingleInstanceState.importing);

        tracker
          ..markImportFinished()
          ..dispose();
        expect(tracker.state, SingleInstanceState.idle);
      });
    });
  });
}
