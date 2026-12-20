import 'dart:async';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/compute/compute_pool_base.dart';
import 'package:ssb_runner/platform/compute/compute_pool_native.dart';

int _square(int x) => x * x;

int _throwFormatException() => throw const FormatException('bad payload');

Future<int> _spinForever() async {
  // Block inside the worker isolate until the test force-kills it.
  await Completer<void>().future;
  return 0;
}

/// Error that carries a timer, which cannot be copied into another isolate.
class _TimerBackedError implements Exception {
  new(this.timer);

  final Timer timer;

  @override
  String toString() => 'timer-backed worker error';
}

void main() {
  group('resolveComputePoolSize', () {
    test('never drops below 1 worker even on single-core machines', () {
      expect(resolveComputePoolSize(processorCount: 1), 1);
      expect(resolveComputePoolSize(processorCount: 0), 1);
      expect(resolveComputePoolSize(processorCount: 2), 1);
    });

    test(
      'leaves 1 core for UI/audio on 4-core hosts and caps at maxWorkers',
      () {
        expect(resolveComputePoolSize(processorCount: 4), 3);
        expect(resolveComputePoolSize(processorCount: 8), 4);
        expect(resolveComputePoolSize(processorCount: 16, maxWorkers: 6), 6);
      },
    );
  });

  group('NativeComputePool', () {
    test(
      'runs bursts on a single-core host (1 worker) without hanging',
      () async {
        final pool = NativeComputePool(processorCount: 1);
        addTearDown(pool.dispose);

        await pool.init(maxWorkers: 4);
        expect(pool.workerCount, 1);
        expect(pool.isInitialized, isTrue);

        final results = await Future.wait(<Future<int>>[
          for (var i = 0; i < 12; i++) pool.execute(() => _square(i)),
        ]).timeout(const Duration(seconds: 15));

        expect(results, <int>[for (var i = 0; i < 12; i++) i * i]);
      },
    );

    test('runs concurrent bursts on a 4-core host (3 workers)', () async {
      final pool = NativeComputePool(processorCount: 4);
      addTearDown(pool.dispose);

      await pool.init(maxWorkers: 4);
      expect(pool.workerCount, 3);

      final results = await Future.wait(<Future<int>>[
        for (var i = 0; i < 24; i++) pool.execute(() => _square(i)),
      ]).timeout(const Duration(seconds: 15));

      expect(results, <int>[for (var i = 0; i < 24; i++) i * i]);
    });

    test(
      'auto-initializes once when concurrent execute calls race before init',
      () async {
        // Direct regression for the worker_manager 7.2.9 dynamicSpawning
        // microtask spin-loop when concurrent submissions arrive before any
        // isolate finishes spawning.
        final pool = NativeComputePool(processorCount: 4);
        addTearDown(pool.dispose);

        final results = await Future.wait(<Future<int>>[
          for (var i = 0; i < 12; i++) pool.execute(() => _square(i)),
        ]).timeout(const Duration(seconds: 15));

        expect(pool.isInitialized, isTrue);
        expect(pool.workerCount, 3);
        expect(results, <int>[for (var i = 0; i < 12; i++) i * i]);
      },
    );

    test('propagates task errors without poisoning the worker', () async {
      final pool = NativeComputePool(processorCount: 2);
      addTearDown(pool.dispose);

      await pool.init(maxWorkers: 1);

      await expectLater(
        pool.execute(_throwFormatException),
        throwsA(isA<FormatException>()),
      );

      final next = await pool.execute(() => _square(9));
      expect(next, 81);
    });

    test(
      'fails in-flight task and respawns worker on unexpected isolate exit',
      () async {
        final pool = NativeComputePool(processorCount: 2);
        addTearDown(pool.dispose);

        await pool.init(maxWorkers: 1);
        expect(pool.workerCount, 1);

        final hanging = pool.execute(_spinForever);
        final hangingExpectation = expectLater(
          hanging,
          throwsA(isA<StateError>()),
        );
        // Give the worker a moment to receive the task before force-killing it.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        pool.killWorkerForTest(0);

        await hangingExpectation;

        final recovered = await pool
            .execute(() => _square(7))
            .timeout(const Duration(seconds: 10));
        expect(recovered, 49);
        expect(pool.workerCount, 1);
      },
    );

    test('fails queued tasks on dispose and can be re-initialized', () async {
      final pool = NativeComputePool(processorCount: 2);
      addTearDown(pool.dispose);

      await pool.init(maxWorkers: 1);

      final first = pool.execute(_spinForever);
      final second = pool.execute(() => _square(5));
      final firstExpectation = expectLater(first, throwsA(isA<StateError>()));
      final secondExpectation = expectLater(second, throwsA(isA<StateError>()));
      await Future<void>.delayed(const Duration(milliseconds: 30));

      await pool.dispose();
      expect(pool.isInitialized, isFalse);
      expect(pool.workerCount, 0);

      await Future.wait(<Future<void>>[firstExpectation, secondExpectation]);

      await pool.init(maxWorkers: 2);
      expect(await pool.execute(() => _square(6)), 36);
    });

    test(
      'queues tasks submitted before init and drains them afterwards',
      () async {
        final pool = NativeComputePool(processorCount: 4);
        addTearDown(pool.dispose);

        final first = pool.execute(() => _square(3));
        final second = pool.execute(() => _square(4));

        expect(pool.isInitialized, isFalse);
        expect(pool.workerCount, 0);

        expect(await first.timeout(const Duration(seconds: 15)), 9);
        expect(await second.timeout(const Duration(seconds: 15)), 16);
        expect(pool.isInitialized, isTrue);
        expect(pool.workerCount, 3);
      },
    );

    test(
      'treats init as idempotent and shares one warm-up across callers',
      () async {
        final pool = NativeComputePool(processorCount: 4);
        addTearDown(pool.dispose);

        final first = pool.init();
        final second = pool.init();
        expect(identical(first, second), isTrue);

        await Future.wait(<Future<void>>[first, second]);
        expect(pool.workerCount, 3);

        // Once warm, init returns a completed future and spawns nothing.
        await pool.init();
        await pool.init(maxWorkers: 1);
        expect(pool.workerCount, 3);
      },
    );

    test('honours an explicit processor count and maxWorkers', () async {
      final capped = NativeComputePool(processorCount: 8);
      addTearDown(capped.dispose);
      await capped.init(maxWorkers: 2);
      expect(capped.workerCount, 2);

      final defaultCap = NativeComputePool(processorCount: 16);
      addTearDown(defaultCap.dispose);
      await defaultCap.init();
      expect(defaultCap.workerCount, 4, reason: 'the default cap is 4 workers');

      final singleCore = NativeComputePool(processorCount: 1);
      addTearDown(singleCore.dispose);
      await singleCore.init(maxWorkers: 8);
      expect(singleCore.workerCount, 1);
    });

    test(
      'abandons the warm-up and fails queued tasks when disposed mid-init',
      () async {
        final pool = NativeComputePool(processorCount: 4);
        addTearDown(pool.dispose);

        final initFuture = pool.init();
        final queued = pool.execute(() => _square(2));
        final queuedExpectation = expectLater(
          queued,
          throwsA(isA<StateError>()),
        );

        await pool.dispose();
        await initFuture;
        await queuedExpectation;

        expect(pool.isInitialized, isFalse);
        expect(pool.workerCount, 0);
      },
    );

    test('re-warms automatically for execute after dispose', () async {
      final pool = NativeComputePool(processorCount: 2);
      addTearDown(pool.dispose);

      await pool.init(maxWorkers: 1);
      await pool.dispose();
      expect(pool.isInitialized, isFalse);
      expect(pool.workerCount, 0);

      // dispose() does not latch: the next submission warms the pool again.
      expect(await pool.execute(() => _square(5)), 25);
      expect(pool.isInitialized, isTrue);
      expect(pool.workerCount, 1);
    });

    test(
      'respawns an idle worker after a crash and keeps serving tasks',
      () async {
        final pool = NativeComputePool(processorCount: 2);
        addTearDown(pool.dispose);

        await pool.init(maxWorkers: 1);
        expect(pool.workerCount, 1);

        // Kill a worker that holds no task: the pool has to notice the exit and
        // replace it, so the next submissions still complete.
        pool.killWorkerForTest(0);

        var squared = -1;
        for (var attempt = 0; attempt < 20 && squared != 49; attempt++) {
          // The dying worker fails a task submitted inside the crash window;
          // retrying keeps the assertion independent of the respawn timing.
          squared = await pool
              .execute(() => _square(7))
              .catchError((Object error) => -1)
              .timeout(const Duration(seconds: 15));
        }

        expect(squared, 49);
        expect(pool.isInitialized, isTrue);
        expect(pool.workerCount, 1);
      },
    );

    test(
      'rejects a task that cannot cross the isolate boundary and stays usable',
      () async {
        final pool = NativeComputePool(processorCount: 2);
        addTearDown(pool.dispose);

        await pool.init(maxWorkers: 1);

        // A closure that captures a ReceivePort is not sendable, so handing the
        // task to the worker fails before it runs; that task must fail on its
        // own instead of poisoning the worker or the queue.
        final unsendable = ReceivePort();
        addTearDown(unsendable.close);

        await expectLater(
          pool.execute(() => unsendable.hashCode),
          throwsA(isA<ArgumentError>()),
        );

        expect(await pool.execute(() => _square(7)), 49);
        expect(pool.workerCount, 1);
      },
    );

    test('forwards the worker stack trace with the task error', () async {
      final pool = NativeComputePool(processorCount: 2);
      addTearDown(pool.dispose);

      await pool.init(maxWorkers: 1);

      Object? caught;
      StackTrace? caughtStack;
      try {
        await pool.execute(_throwFormatException);
      } on FormatException catch (error, stackTrace) {
        caught = error;
        caughtStack = stackTrace;
      }

      expect(caught, isA<FormatException>());
      expect((caught! as FormatException).message, 'bad payload');
      expect(caughtStack, isNotNull);
      expect(caughtStack.toString(), contains('compute_pool_test_case.dart'));
      expect(await pool.execute(() => _square(8)), 64);
    });

    test(
      'reports worker payloads that cannot cross the isolate boundary',
      () async {
        final pool = NativeComputePool(processorCount: 2);
        addTearDown(pool.dispose);

        await pool.init(maxWorkers: 1);

        Matcher reportsSendFailure() => throwsA(
          isA<String>().having(
            (message) => message,
            'message',
            contains('isolate message'),
          ),
        );

        // A timer holds native state, so a task returning one cannot be sent
        // back; the pool has to surface an error instead of hanging.
        await expectLater(
          pool.execute(() => Timer(const Duration(minutes: 1), () {})),
          reportsSendFailure(),
        );
        // The same applies to an error object that carries one; it reaches the
        // caller as its text instead of as a live object.
        await expectLater(
          pool.execute(
            () => throw _TimerBackedError(
              Timer(const Duration(minutes: 1), () {}),
            ),
          ),
          throwsA(equals('timer-backed worker error')),
        );

        expect(await pool.execute(() => _square(6)), 36);
      },
    );
  });

  group('computePool', () {
    test('is a cold process-wide pool', () {
      expect(computePool, isA<ComputePool>());
      expect(computePool.isInitialized, isFalse);
      expect(computePool.workerCount, 0);
    });
  });
}
