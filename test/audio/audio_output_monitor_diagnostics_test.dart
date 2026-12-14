import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_alert_state.dart';
import 'package:ssb_runner/audio/audio_monitor_log.dart';
import 'package:ssb_runner/audio/audio_output_monitor.dart';
import 'package:ssb_runner/audio/audio_output_probe.dart';
import 'package:ssb_runner/logging/app_logger.dart';

const _engineReady = AudioEngineStatus(initialized: true);

AudioOutputStatus _status({
  AudioProbeSource source = AudioProbeSource.coreAudio,
  bool muted = false,
}) {
  return AudioOutputStatus(
    device: const AudioOutputDevice(hasDevice: true, deviceName: 'Speakers'),
    volume: 0.5,
    muted: muted,
    source: source,
  );
}

class _FakeProbe implements AudioOutputProbe {
  new(this.status, {this.supportsEvents = false});

  AudioOutputStatus status;
  final StreamController<void> _events = StreamController<void>.broadcast();
  int reads = 0;
  bool throwOnRead = false;

  @override
  final bool supportsEvents;

  @override
  Stream<void> get events => _events.stream;

  void emitError(Object error) => _events.addError(error);

  @override
  Future<AudioOutputStatus> read() async {
    reads++;
    if (throwOnRead) {
      throw StateError('probe exploded');
    }
    return status;
  }

  @override
  Future<void> dispose() async {
    if (!_events.isClosed) await _events.close();
  }
}

class _FakeVisibility implements AudioWindowVisibility {
  new({this.throwOnChanges = false});

  final bool throwOnChanges;

  @override
  bool get isVisible => true;

  @override
  Stream<bool> get changes => throwOnChanges
      ? throw StateError('no visibility channel')
      : const Stream<bool>.empty();

  @override
  Future<void> dispose() async {}
}

AudioOutputMonitor _monitor(
  _FakeProbe probe, {
  AudioEngineStatus Function()? readEngine,
  AudioWindowVisibility Function()? visibilityFactory,
  DateTime Function()? clock,
  Future<void> Function(Future<void> Function() task)? sampleScheduler,
  bool disabled = false,
}) {
  return AudioOutputMonitor(
    sources: AudioMonitorSources(
      probe: probe,
      readEngine: readEngine ?? () => _engineReady,
    ),
    timing: AudioMonitorTiming(
      clock: clock,
      sampleScheduler: sampleScheduler,
      pollInterval: const Duration(seconds: 2),
    ),
    visibilityFactory: visibilityFactory,
    disabled: disabled,
  );
}

void main() {
  late AppLogger loggerRecorder;

  setUp(() {
    loggerRecorder = AppLogger.memoryBacked();
    installLogger(loggerRecorder);
  });

  tearDown(() => installLogger(AppLogger.consoleOnly()));

  bool logged(String needle) =>
      loggerRecorder.diagnosticLines.any((line) => line.contains(needle));

  testWidgets('refresh() takes a sample without waiting for the poll', (
    tester,
  ) async {
    final probe = _FakeProbe(_status());
    final scheduled = <Future<void> Function()>[];
    final monitor = _monitor(
      probe,
      sampleScheduler: (task) {
        scheduled.add(task);
        return Future<void>.value();
      },
    )..start();
    expect(probe.reads, 0);

    await monitor.refresh();
    expect(scheduled, hasLength(2));

    for (final task in scheduled) {
      await task();
    }
    expect(probe.reads, 2);
    expect(monitor.snapshot.value.reason, AudioAlertReason.none);
    monitor.dispose();
  });

  testWidgets('an event-channel error degrades to polling', (tester) async {
    final probe = _FakeProbe(_status(), supportsEvents: true);
    final monitor = _monitor(probe)..start();
    await tester.pump(Duration.zero);
    expect(probe.reads, 1);

    probe.emitError(StateError('event channel died'));
    await tester.pump();
    expect(logged('audio output events unavailable'), isTrue);

    // The periodic read still decides the state.
    await tester.pump(const Duration(seconds: 2));
    expect(probe.reads, 2);
    monitor.dispose();
  });

  testWidgets('a visibility factory that throws keeps the full poll rate', (
    tester,
  ) async {
    final probe = _FakeProbe(_status());
    final monitor = _monitor(
      probe,
      visibilityFactory: () => throw StateError('no window handle'),
    )..start();

    await tester.pump(Duration.zero);
    expect(probe.reads, 1);
    expect(logged('window visibility unavailable'), isTrue);

    await tester.pump(const Duration(seconds: 2));
    expect(probe.reads, 2);
    monitor.dispose();
  });

  testWidgets('a visibility stream that cannot be listened to keeps polling', (
    tester,
  ) async {
    final probe = _FakeProbe(_status());
    final monitor = _monitor(
      probe,
      visibilityFactory: () => _FakeVisibility(throwOnChanges: true),
    )..start();

    await tester.pump(Duration.zero);
    expect(probe.reads, 1);
    expect(logged('window visibility events unavailable'), isTrue);

    await tester.pump(const Duration(seconds: 2));
    expect(probe.reads, 2);
    monitor.dispose();
  });

  testWidgets('a throwing probe read is logged and the next poll recovers', (
    tester,
  ) async {
    final probe = _FakeProbe(_status(muted: true))..throwOnRead = true;
    final monitor = _monitor(probe)..start();

    await tester.pump(Duration.zero);
    expect(probe.reads, 1);
    expect(logged('audio output read failed'), isTrue);
    // Nothing was applied yet, so the badge is still healthy.
    expect(monitor.snapshot.value.reason, AudioAlertReason.none);

    probe.throwOnRead = false;
    await tester.pump(const Duration(seconds: 2));
    expect(probe.reads, 2);
    expect(monitor.snapshot.value.reason, AudioAlertReason.muted);
    monitor.dispose();
  });

  testWidgets('a dead engine is logged as a warning transition', (
    tester,
  ) async {
    final probe = _FakeProbe(_status());
    final monitor = _monitor(
      probe,
      readEngine: () => const AudioEngineStatus(initialized: false),
    )..start();

    await tester.pump(Duration.zero);

    expect(monitor.snapshot.value.reason, AudioAlertReason.engineDown);
    expect(logged('audio output alert'), isTrue);
    monitor.dispose();
  });

  testWidgets('an unknown probe degrades silently and logs only once', (
    tester,
  ) async {
    final probe = _FakeProbe(_status(source: AudioProbeSource.error));
    final monitor = _monitor(probe)..start();

    await tester.pump(Duration.zero);
    expect(monitor.snapshot.value.source, AudioProbeSource.error);
    expect(monitor.snapshot.value.hasAlert, isFalse);
    expect(logged('audio output probe unavailable'), isTrue);

    await tester.pump(const Duration(seconds: 2));
    expect(probe.reads, 2);
    final entries = loggerRecorder.diagnosticLines
        .where((line) => line.contains('audio output probe unavailable'))
        .length;
    expect(
      entries,
      1,
      reason: 'a permanent degradation must not flood the log',
    );
    monitor.dispose();
  });

  testWidgets('a monitor without an injected probe uses the platform probe', (
    tester,
  ) async {
    // `disabled` keeps the platform probe from being read, so the test only
    // covers the construction-time fallback.
    final monitor = AudioOutputMonitor(disabled: true)..start();

    expect(monitor.snapshot.value.disabled, isTrue);
    expect(monitor.snapshot.value.hasAlert, isFalse);
    monitor.dispose();
  });

  test(
    'platform threshold and default poll interval cover both Linux and desktop',
    () {
      expect(
        AudioOutputMonitor.platformReadThresholdFor(isLinux: true),
        isNull,
      );
      expect(
        AudioOutputMonitor.platformReadThresholdFor(isLinux: false),
        const Duration(milliseconds: 8),
      );
      expect(
        AudioOutputMonitor.defaultPollIntervalFor(isLinux: true),
        const Duration(seconds: 3),
      );
      expect(
        AudioOutputMonitor.defaultPollIntervalFor(isLinux: false),
        const Duration(seconds: 2),
      );
    },
  );

  test('a slow platform leg is logged with its threshold', () {
    // Linux passes a null platformBudget, so the platform branch of the log
    // would otherwise never execute on that platform.
    AudioMonitorLog().reportSampleTiming(
      post: Duration.zero,
      platform: const Duration(milliseconds: 20),
      postBudget: const Duration(milliseconds: 100),
      platformBudget: const Duration(milliseconds: 8),
    );

    expect(logged('audio output sample was slow'), isTrue);
  });
}
