import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_alert_state.dart';
import 'package:ssb_runner/audio/audio_output_probe.dart';
import 'package:ssb_runner/logging/app_logger.dart';

import '../helpers/fake_soloud_client.dart';

class _FakeProcess implements Process {
  final StreamController<List<int>> stdoutController =
      StreamController<List<int>>.broadcast();
  final StreamController<List<int>> stderrController =
      StreamController<List<int>>.broadcast();
  final Completer<int> exitCodeCompleter = Completer<int>();

  bool killed = false;

  @override
  Stream<List<int>> get stdout => stdoutController.stream;

  @override
  Stream<List<int>> get stderr => stderrController.stream;

  @override
  Future<int> get exitCode => exitCodeCompleter.future;

  @override
  int get pid => 4242;

  @override
  IOSink get stdin => throw UnimplementedError();

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    if (!exitCodeCompleter.isCompleted) {
      exitCodeCompleter.complete(-1);
    }
    return true;
  }

  Future<void> close() async {
    if (!stdoutController.isClosed) await stdoutController.close();
    if (!stderrController.isClosed) await stderrController.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('platform map', () {
    test('reads volume, mute, device name, and selects OS source', () {
      final macStatus = statusFromPlatformMap({
        'hasDevice': true,
        'deviceName': 'MacBook Pro Speakers',
        'volume': 0.42,
        'muted': false,
      }, isMacOS: true);

      expect(macStatus.hasDevice, isTrue);
      expect(macStatus.deviceName, 'MacBook Pro Speakers');
      expect(macStatus.volume, 0.42);
      expect(macStatus.muted, isFalse);
      expect(macStatus.isUnknown, isFalse);
      expect(macStatus.source, AudioProbeSource.coreAudio);

      final winStatus = statusFromPlatformMap({
        'hasDevice': true,
        'volume': 0.7,
        'muted': true,
      }, isMacOS: false);
      expect(winStatus.source, AudioProbeSource.wasapi);
      expect(statusFromPlatformMap(null), AudioOutputStatus.unknown);
    });

    test('keeps missing or mistyped fields unknown', () {
      final status = statusFromPlatformMap({
        'hasDevice': 'yes',
        'volume': 'loud',
      });

      expect(status.hasDevice, isNull);
      expect(status.volume, isNull);
      expect(status.muted, isNull);
      expect(status.isUnknown, isTrue);
    });

    test('clamps out-of-range volumes', () {
      expect(
        statusFromPlatformMap({'volume': 1.7, 'muted': false}).volume,
        1.0,
      );
      expect(
        statusFromPlatformMap({'volume': -0.2, 'muted': false}).volume,
        0.0,
      );
    });
  });

  group('pactl subscribe lines', () {
    test('accepts sink events', () {
      expect(isPactlSinkEvent("Event 'change' on sink #0"), isTrue);
      expect(isPactlSinkEvent("Event 'new' on sink #3"), isTrue);
    });

    test('ignores per-stream and capture events', () {
      expect(isPactlSinkEvent("Event 'change' on sink-input #12"), isFalse);
      expect(isPactlSinkEvent("Event 'change' on source #2"), isFalse);
      expect(isPactlSinkEvent(''), isFalse);
    });
  });

  group('pactl json parsing', () {
    const sinksJson = '''
[
  {
    "index": 0,
    "state": "SUSPENDED",
    "name": "alsa_output.pci-0000_00_1f.3.analog-stereo",
    "description": "Built-in Audio Analog Stereo",
    "mute": false,
    "volume": {
      "front-left": {"value": 32768, "value_percent": "50%", "db": "-18.06 dB"},
      "front-right": {"value": 32768, "value_percent": "50%", "db": "-18.06 dB"}
    }
  }
]
''';

    test('reads the name, volume and mute of every sink', () {
      final sinks = parsePactlSinks(sinksJson);

      expect(sinks, isNotNull);
      expect(sinks, hasLength(1));
      expect(sinks!.single.name, 'alsa_output.pci-0000_00_1f.3.analog-stereo');
      expect(sinks.single.volume, 0.5);
      expect(sinks.single.muted, isFalse);
    });

    test('clamps a volume above 100%', () {
      final sinks = parsePactlSinks('''
[
  {
    "name": "loud",
    "volume": {
      "mono": {"value": 70000}
    }
  }
]
''');

      expect(sinks!.single.volume, 1.0);
    });

    test('keeps a missing volume and mute unknown', () {
      final sinks = parsePactlSinks('[{"name": "broken"}]');

      expect(sinks!.single.name, 'broken');
      expect(sinks.single.volume, isNull);
      expect(sinks.single.muted, isNull);
    });

    test('an empty list means the server has no sink', () {
      expect(parsePactlSinks('[]'), isEmpty);
    });

    test('returns null for a pactl without --format=json', () {
      expect(
        parsePactlSinks('Sink #0\n\tState: SUSPENDED\n\tMute: no\n'),
        isNull,
      );
      expect(parsePactlSinks(''), isNull);
    });

    test('reads the default sink name', () {
      expect(
        parsePactlDefaultSink('{"default_sink_name": "alsa_output.speakers"}'),
        'alsa_output.speakers',
      );
    });

    test('a missing default sink name is null', () {
      expect(parsePactlDefaultSink('{"default_sink_name": ""}'), isNull);
      expect(parsePactlDefaultSink('{"server_name": "pulse"}'), isNull);
      expect(parsePactlDefaultSink('not json'), isNull);
    });
  });

  group('pactl default sink', () {
    const speakers = PactlSink(name: 'speakers');
    const headset = PactlSink(name: 'headset');

    test('a single sink is the default by definition', () {
      expect(selectPactlSink(const [speakers], null), same(speakers));
    });

    test('several sinks need a matching default name', () {
      expect(
        selectPactlSink(const [speakers, headset], 'headset'),
        same(headset),
      );
    });

    test('no default endpoint means no selectable sink', () {
      // No sinks at all, no default name, or a stale default name.
      expect(selectPactlSink(const [], null), isNull);
      expect(selectPactlSink(const [speakers, headset], null), isNull);
      expect(selectPactlSink(const [speakers, headset], 'unplugged'), isNull);
    });
  });

  group('wpctl parsing', () {
    test('reads a plain volume', () {
      final status = parseWpctlVolume('Volume: 0.65\n');

      expect(status.volume, 0.65);
      expect(status.muted, isFalse);
      expect(status.source, AudioProbeSource.wpctl);
    });

    test('reads the muted marker', () {
      final status = parseWpctlVolume('Volume: 0.30 [MUTED]\n');

      expect(status.volume, 0.30);
      expect(status.muted, isTrue);
    });

    test('keeps an unparsable volume unknown but the device present', () {
      final status = parseWpctlVolume('Cannot connect to PipeWire\n');

      expect(status.volume, isNull);
      expect(status.hasDevice, isTrue);
      expect(status.muted, isNull);
      expect(status.isUnknown, isTrue);
    });
  });

  group('UnsupportedAudioOutputProbe', () {
    test('returns empty events and unknown status', () async {
      const probe = UnsupportedAudioOutputProbe();
      expect(probe.supportsEvents, isFalse);
      expect(await probe.events.toList(), isEmpty);
      expect(await probe.read(), AudioOutputStatus.unknown);
      await probe.dispose();
    });
  });

  group('PlatformChannelAudioOutputProbe', () {
    const methodChannel = MethodChannel('ssb_runner/audio_output');
    const eventChannel = EventChannel('ssb_runner/audio_output/events');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(eventChannel, null);
    });

    test(
      'reads map, handles MissingPluginException and PlatformException',
      () async {
        final probe = PlatformChannelAudioOutputProbe();
        expect(probe.supportsEvents, isTrue);

        // No mock installed yet -> MissingPluginException -> unknown.
        expect(await probe.read(), AudioOutputStatus.unknown);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(methodChannel, (call) async {
              if (call.method == 'read') {
                return <String, Object?>{
                  'hasDevice': true,
                  'deviceName': 'Studio Monitor',
                  'volume': 0.6,
                  'muted': false,
                };
              }
              return null;
            });

        final status = await probe.read();
        expect(status.hasDevice, isTrue);
        expect(status.deviceName, 'Studio Monitor');
        expect(status.volume, 0.6);
        expect(status.muted, isFalse);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(methodChannel, (call) async {
              throw PlatformException(code: 'AUDIO_ERR', message: 'failed');
            });

        final errored = await probe.read();
        expect(errored.source, AudioProbeSource.error);
        await probe.dispose();
      },
    );

    test('subscribes to platform EventChannel wake-up notifications', () async {
      final probe = PlatformChannelAudioOutputProbe();
      MockStreamHandlerEventSink? eventSink;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(
            eventChannel,
            MockStreamHandler.inline(
              onListen: (arguments, events) {
                eventSink = events;
                events.success(null);
              },
              onCancel: (arguments) => eventSink = null,
            ),
          );

      var eventCount = 0;
      final sub = probe.events.listen((_) => eventCount++);
      addTearDown(sub.cancel);

      await Future<void>.delayed(Duration.zero);
      expect(eventCount, 1);
      eventSink?.success('changed');
      await Future<void>.delayed(Duration.zero);
      expect(eventCount, 2);
      await probe.dispose();
    });
  });

  group('LinuxAudioOutputProbe', () {
    test('reads single pactl sink and multi-sink with pactl info', () async {
      final commands = <String>[];
      final singleSinkProbe = LinuxAudioOutputProbe(
        runProcess: (cmd, args) async {
          commands.add('$cmd ${args.join(' ')}');
          return ProcessResult(
            1,
            0,
            '[{"name": "analog", "mute": false, "volume": {"mono": {"value": 32768}}}]',
            '',
          );
        },
      );

      final single = await singleSinkProbe.read();
      expect(single.hasDevice, isTrue);
      expect(single.deviceName, 'analog');
      expect(single.volume, 0.5);
      expect(single.muted, isFalse);
      expect(single.source, AudioProbeSource.pactl);
      expect(commands, ['pactl --format=json list sinks']);

      commands.clear();
      final multiSinkProbe = LinuxAudioOutputProbe(
        runProcess: (cmd, args) async {
          commands.add('$cmd ${args.join(' ')}');
          if (args.contains('sinks')) {
            return ProcessResult(
              1,
              0,
              '[{"name": "hdmi", "mute": true, "volume": {"mono": {"value": 65536}}}, '
                  '{"name": "usb", "mute": false, "volume": {"mono": {"value": 16384}}}]',
              '',
            );
          }
          return ProcessResult(1, 0, '{"default_sink_name": "usb"}', '');
        },
      );

      final multi = await multiSinkProbe.read();
      expect(multi.deviceName, 'usb');
      expect(multi.volume, 0.25);
      expect(multi.muted, isFalse);
      expect(commands, [
        'pactl --format=json list sinks',
        'pactl --format=json info',
      ]);
      await singleSinkProbe.dispose();
      await multiSinkProbe.dispose();
    });

    test('returns hasDevice=false when pactl has no usable sink', () async {
      final emptyProbe = LinuxAudioOutputProbe(
        runProcess: (cmd, args) async => ProcessResult(1, 0, '[]', ''),
      );
      final emptyStatus = await emptyProbe.read();
      expect(emptyStatus.hasDevice, isFalse);
      expect(emptyStatus.source, AudioProbeSource.pactl);

      final staleDefaultProbe = LinuxAudioOutputProbe(
        runProcess: (cmd, args) async {
          if (args.contains('sinks')) {
            return ProcessResult(1, 0, '[{"name": "a"}, {"name": "b"}]', '');
          }
          return ProcessResult(1, 1, '', 'info failed');
        },
      );
      final staleStatus = await staleDefaultProbe.read();
      expect(staleStatus.hasDevice, isFalse);
      expect(staleStatus.source, AudioProbeSource.pactl);
      await emptyProbe.dispose();
      await staleDefaultProbe.dispose();
    });

    test('falls back to wpctl when pactl fails or outputs non-JSON, and unknown if both fail', () async {
      final wpctlFallback = LinuxAudioOutputProbe(
        runProcess: (cmd, args) async {
          if (cmd == 'pactl') {
            return ProcessResult(1, 0, 'Sink #0\n\tMute: no', '');
          }
          return ProcessResult(1, 0, 'Volume: 0.40 [MUTED]\n', '');
        },
      );
      final wpctlStatus = await wpctlFallback.read();
      expect(wpctlStatus.source, AudioProbeSource.wpctl);
      expect(wpctlStatus.volume, 0.40);
      expect(wpctlStatus.muted, isTrue);

      final bothMissing = LinuxAudioOutputProbe(
        runProcess: (cmd, args) =>
            Future<ProcessResult>.error(ProcessException(cmd, args)),
      );
      expect(await bothMissing.read(), AudioOutputStatus.unknown);

      await wpctlFallback.dispose();
      await bothMissing.dispose();
    });

    test('subscribe streams sink events, reconnects after exit, and kills on dispose', () {
      fakeAsync((async) {
        final spawned = <_FakeProcess>[];
        final probe = LinuxAudioOutputProbe(
          restartDelay: const Duration(seconds: 2),
          startProcess: (cmd, args) async {
            final proc = _FakeProcess();
            spawned.add(proc);
            return proc;
          },
        );
        expect(probe.supportsEvents, isTrue);

        var eventCount = 0;
        final events = probe.events;
        expect(probe.events, equals(events));
        final sub = events.listen((_) => eventCount++);

        async.flushMicrotasks();
        expect(spawned, hasLength(1));

        // Sink event triggers stream; sink-input/source events are filtered out.
        spawned.first.stdoutController
          ..add(utf8.encode("Event 'change' on sink-input #9\n"))
          ..add(utf8.encode("Event 'change' on sink #0\n"));
        spawned.first.stderrController.add(utf8.encode('warning\n'));
        async.flushMicrotasks();
        expect(eventCount, 1);

        // Unexpected exit schedules a restart after restartDelay.
        spawned.first.exitCodeCompleter.complete(1);
        async
          ..flushMicrotasks()
          ..elapse(const Duration(seconds: 2));
        expect(spawned, hasLength(2));

        // Cancelling subscription kills the active subscribe process.
        unawaited(sub.cancel());
        async.flushMicrotasks();
        expect(spawned[1].killed, isTrue);

        unawaited(probe.dispose());
        async.flushMicrotasks();
        for (final proc in spawned) {
          unawaited(proc.close());
        }
      });
    });

    test(
      'subscribe tolerates ProcessException when pactl is missing',
      () async {
        final probe = LinuxAudioOutputProbe(
          startProcess: (cmd, args) =>
              Future<Process>.error(ProcessException(cmd, args)),
        );
        final sub = probe.events.listen((_) {});
        await Future<void>.delayed(Duration.zero);
        await sub.cancel();
        await probe.dispose();
      },
    );
  });

  group('platform factories, sound settings & SoLoud status', () {
    const methodChannel = MethodChannel('ssb_runner/audio_output');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, null);
      installLogger(AppLogger.consoleOnly());
    });

    test('createAudioOutputProbe selects probe by OS', () async {
      final linux = createAudioOutputProbe(
        isLinux: true,
        isMacOS: false,
        isWindows: false,
      );
      final mac = createAudioOutputProbe(
        isLinux: false,
        isMacOS: true,
        isWindows: false,
      );
      final win = createAudioOutputProbe(
        isLinux: false,
        isMacOS: false,
        isWindows: true,
      );
      final other = createAudioOutputProbe(
        isLinux: false,
        isMacOS: false,
        isWindows: false,
      );

      expect(linux, isA<LinuxAudioOutputProbe>());
      expect(mac, isA<PlatformChannelAudioOutputProbe>());
      expect(win, isA<PlatformChannelAudioOutputProbe>());
      expect(other, isA<UnsupportedAudioOutputProbe>());

      await linux.dispose();
      await mac.dispose();
      await win.dispose();
      await other.dispose();
    });

    test(
      'openSystemSoundSettings dispatches per OS and logs failures',
      () async {
        final methods = <String>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(methodChannel, (call) async {
              methods.add(call.method);
              return null;
            });

        await openSystemSoundSettings(
          isMacOS: true,
          isWindows: false,
          isLinux: false,
        );
        expect(methods, ['openSoundSettings']);

        final launched = <({String exe, List<String> args, bool inShell})>[];
        Future<Process> fakeStart(
          String exe,
          List<String> args, {
          bool runInShell = false,
        }) async {
          launched.add((exe: exe, args: args, inShell: runInShell));
          final proc = _FakeProcess();
          addTearDown(proc.close);
          return proc;
        }

        await openSystemSoundSettings(startProcess: fakeStart);
        launched.clear();

        await openSystemSoundSettings(
          isMacOS: false,
          isWindows: true,
          isLinux: false,
          startProcess: fakeStart,
        );
        await openSystemSoundSettings(
          isMacOS: false,
          isWindows: false,
          isLinux: true,
          startProcess: fakeStart,
        );
        expect(launched, hasLength(2));
        expect(launched[0].exe, 'cmd');
        expect(launched[0].inShell, isTrue);
        expect(launched[1].exe, 'pavucontrol');

        final logger = AppLogger.memoryBacked();
        installLogger(logger);
        await openSystemSoundSettings(
          isMacOS: false,
          isWindows: false,
          isLinux: true,
          startProcess: (exe, args, {runInShell = false}) =>
              Future<Process>.error(ProcessException(exe, args)),
        );
        expect(
          logger.diagnosticLines.any(
            (line) => line.contains('opening sound settings failed'),
          ),
          isTrue,
        );
      },
    );

    test(
      'readSoLoudEngineStatus maps initialized, device state, and errors',
      () {
        final client = FakeSoLoudClient()..isInitialized = false;
        expect(readSoLoudEngineStatus(client: client).initialized, isFalse);

        client
          ..isInitialized = true
          ..deviceState = AudioDeviceState.stopped;
        final healthy = readSoLoudEngineStatus(client: client);
        expect(healthy.initialized, isTrue);
        expect(healthy.deviceUninitialized, isFalse);

        client.deviceState = AudioDeviceState.uninitialized;
        final faulty = readSoLoudEngineStatus(client: client);
        expect(faulty.initialized, isTrue);
        expect(faulty.deviceUninitialized, isTrue);

        client.throwOnGetDeviceState = true;
        final unknown = readSoLoudEngineStatus(client: client);
        expect(unknown.initialized, isNull);
      },
    );
  });
}
