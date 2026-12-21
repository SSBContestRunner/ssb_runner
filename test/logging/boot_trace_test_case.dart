import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/boot_trace.dart';

void main() {
  late AppLogger recorder;
  late AppLogger previous;

  setUp(() {
    previous = log;
    recorder = AppLogger.memoryBacked();
    installLogger(recorder);
    addTearDown(() => installLogger(previous));
  });

  String loggedLines() => recorder.diagnosticLines.join('\n');

  test('start stamps the entry time once and measures elapsed time', () {
    final trace = BootTrace();

    expect(trace.phase, 'preFrame');
    expect(trace.startedAtUtc, isNull);
    expect(trace.sinceProcessMs, isNull);
    expect(trace.stepIndex, 0);
    expect(trace.lastStep, isNull);

    trace.start();
    final startedAt = trace.startedAtUtc;
    expect(startedAt, isNotNull);
    expect(trace.sinceProcessMs, isNotNull);
    expect(trace.elapsedMs, greaterThanOrEqualTo(0));

    // A second start must not restart the timeline.
    trace.start();
    expect(trace.startedAtUtc, same(startedAt));
  });

  test('first frame and ready update the phase and clear the stage', () {
    final trace = BootTrace()..start();
    final stages = <String?>[];
    trace.stage
      ..addListener(() => stages.add(trace.stage.value))
      ..value = 'window';

    trace.markFirstFrame();
    expect(trace.phase, 'firstFrame');
    final firstFrameAt = trace.firstFrameAtUtc;
    expect(firstFrameAt, isNotNull);

    trace.markFirstFrame();
    expect(trace.firstFrameAtUtc, same(firstFrameAt));

    trace.markReady();
    expect(trace.phase, 'ready');
    expect(trace.stage.value, isNull);
    expect(stages, <String?>['window', null]);
  });

  test('step records a padded start/ok pair and publishes the stage', () async {
    final trace = BootTrace()..start();
    final stages = <String?>[];
    trace.stage.addListener(() => stages.add(trace.stage.value));
    addTearDown(trace.stage.dispose);

    final result = await trace.step<int>(
      'window',
      () async => 42,
      fields: const <String, Object?>{'attempt': 1},
    );

    expect(result, 42);
    expect(trace.stepIndex, 1);
    expect(trace.lastStep, 'window');
    expect(trace.phase, 'booting');
    expect(trace.stage.value, 'window');
    expect(stages, <String?>['window']);

    await trace.step<void>('plugins', () async {});
    expect(trace.stepIndex, 2);

    final lines = loggedLines();
    expect(lines, contains('msg="BOOT 01 window start"'));
    expect(lines, contains('attempt=1'));
    expect(lines, contains('msg="BOOT 01 window ok"'));
    expect(lines, contains('msg="BOOT 02 plugins start"'));
    expect(lines, contains('msg="BOOT 02 plugins ok"'));
    expect(lines, contains('durMs='));
  });

  test('step logs the failure with its stack and rethrows', () async {
    final trace = BootTrace()..start();

    await expectLater(
      trace.step<void>('plugins', () async => throw StateError('kaput')),
      throwsStateError,
    );

    final lines = loggedLines();
    expect(lines, contains('msg="BOOT 01 plugins failed"'));
    expect(lines, contains('error: Bad state: kaput'));
    expect(lines, contains('ERROR'));
    expect(trace.lastStep, 'plugins');
    expect(trace.stage.value, 'plugins');
  });
}
