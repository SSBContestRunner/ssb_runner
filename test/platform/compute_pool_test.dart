import 'dart:async';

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
  });
}
