import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/update/io_update_transport.dart';
import 'package:ssb_runner/platform/update/update_host_actions_native.dart';
import 'package:ssb_runner/platform/window/window_geometry.dart';
import 'package:ssb_runner/update/update.dart';

import '../helpers/fake_window.dart';

class _RecordingPorts {
  final List<({String executable, List<String> args})> starts = [];
  final List<({String source, String target, String modeSource})> copies = [];
  int exits = 0;
  bool startResult = true;
  bool copyResult = true;

  HostProcessPorts get ports => HostProcessPorts(
    run: (executable, args) async => ProcessResult(0, 0, '', ''),
    start: (executable, args) async {
      starts.add((executable: executable, args: args));
      return startResult;
    },
    exit: HostExitPorts(resolveWindow: () => null, exitProcess: (_) => exits++),
    copy: (source, target, modeSource) async {
      copies.add((source: source, target: target, modeSource: modeSource));
      return copyResult;
    },
  );
}

void main() {
  test(
    'the default transport is configured and rejects insecure targets',
    () async {
      final transport = IoUpdateTransport();
      expect(transport, isA<UpdateTransport>());
      await expectLater(
        transport.send('GET', Uri.parse('http://example.com/manifest.json')),
        throwsA(isA<UpdateException>()),
      );
      transport.close();
    },
  );

  test('host exit ports close the window or terminate the process', () async {
    final window = FakeWindow();
    debugGetCurrentWindow = () => window;
    addTearDown(resetWindowGeometryForTesting);

    await const HostProcessPorts().exit.closeOrExit();
    expect(window.calls, contains('close'));

    final exited = <int>[];
    final ports = HostExitPorts(
      resolveWindow: () => null,
      exitProcess: exited.add,
    );
    await ports.closeOrExit();
    expect(exited, [0]);
  });

  test(
    'default host ports run processes, spawn detached and copy files',
    () async {
      const ports = HostProcessPorts();
      final windows = Platform.isWindows;
      final echo = await ports.run(
        windows ? 'cmd' : 'echo',
        windows ? ['/c', 'echo', 'hello'] : ['hello'],
      );
      expect(echo.exitCode, 0);
      expect('${echo.stdout}'.trim(), contains('hello'));

      expect(
        await ports.start(
          windows ? 'cmd' : 'sh',
          windows ? ['/c', 'exit'] : ['-c', 'true'],
        ),
        isTrue,
      );
      expect(
        await ports.start('/nonexistent/ssb-runner-missing', const []),
        isFalse,
      );

      final root = Directory.systemTemp.createTempSync('ssb_host_copy');
      addTearDown(() => root.deleteSync(recursive: true));
      final source = File('${root.path}/source.sh')
        ..writeAsStringSync('echo hi');
      final target = '${root.path}/target.sh';
      final copied = await ports.copy(source.path, target, source.path);
      final fallbackTarget = '${root.path}/fallback.sh';
      final fallback = await ports.copy(
        source.path,
        fallbackTarget,
        '${root.path}/missing-mode-source',
      );
      if (windows) {
        expect(copied, isFalse);
        expect(fallback, isFalse);
      } else {
        expect(copied, isTrue);
        expect(File(target).readAsStringSync(), 'echo hi');
        expect(fallback, isTrue);
        expect(File(fallbackTarget).readAsStringSync(), 'echo hi');
      }
    },
  );

  test(
    'release page uses the platform browser and rejects unsafe URIs',
    () async {
      final expected = {
        UpdatePlatform.windows: (
          'cmd',
          ['/c', 'start', '', 'https://example.com/x'],
        ),
        UpdatePlatform.linux: ('xdg-open', ['https://example.com/x']),
        UpdatePlatform.macos: ('open', ['https://example.com/x']),
      };
      for (final entry in expected.entries) {
        final recording = _RecordingPorts();
        final actions = NativeUpdateHostActions(
          platform: entry.key,
          ports: recording.ports,
        );
        expect(
          await actions.openReleasePage(Uri.parse('https://example.com/x')),
          isTrue,
        );
        expect(recording.starts.single.executable, entry.value.$1);
        expect(recording.starts.single.args, entry.value.$2);
      }
      final none = _RecordingPorts();
      final noPlatform = NativeUpdateHostActions(
        platform: null,
        ports: none.ports,
      );
      expect(
        await noPlatform.openReleasePage(Uri.parse('https://example.com')),
        isFalse,
      );
      expect(
        await noPlatform.openReleasePage(Uri.parse('http://example.com')),
        isFalse,
      );
      expect(none.starts, isEmpty);
    },
  );

  test('reveal and installer calls use the expected host commands', () async {
    final reveal = _RecordingPorts();
    final linux = NativeUpdateHostActions(
      platform: UpdatePlatform.linux,
      ports: reveal.ports,
    );
    expect(await linux.revealFile('/tmp/pkg.deb'), isTrue);
    expect(reveal.starts.single.executable, 'xdg-open');
    expect(reveal.starts.single.args, ['/tmp']);
    await linux.revealFile('pkg.deb');
    expect(reveal.starts.last.args, ['.']);

    final windows = _RecordingPorts();
    final win = NativeUpdateHostActions(
      platform: UpdatePlatform.windows,
      ports: windows.ports,
    );
    expect(await win.revealFile(r'C:\tmp\pkg.exe'), isTrue);
    expect(windows.starts.single.executable, 'explorer.exe');
    expect(windows.starts.single.args, [r'/select,C:\tmp\pkg.exe']);
    expect(await win.openInstaller(r'C:\tmp\pkg.exe'), isTrue);
    expect(windows.starts.last.executable, 'cmd');
    expect(windows.starts.last.args, ['/c', 'start', '', r'C:\tmp\pkg.exe']);

    final mac = _RecordingPorts();
    final macos = NativeUpdateHostActions(
      platform: UpdatePlatform.macos,
      ports: mac.ports,
    );
    expect(await macos.revealFile('/tmp/pkg.dmg'), isTrue);
    expect(mac.starts.single.args, ['-R', '/tmp/pkg.dmg']);
    expect(await macos.openInstaller('/tmp/pkg.dmg'), isTrue);
    expect(mac.starts.last.executable, 'open');
    expect(await linux.openInstaller('/tmp/pkg.deb'), isTrue);
    expect(reveal.starts.last.args, ['/tmp/pkg.deb']);

    final none = _RecordingPorts();
    final noPlatform = NativeUpdateHostActions(
      platform: null,
      ports: none.ports,
    );
    expect(await noPlatform.revealFile('/tmp/pkg'), isFalse);
    expect(await noPlatform.openInstaller('/tmp/pkg'), isFalse);
    expect(none.starts, isEmpty);
  });

  test(
    'staging, detached launch and exit are forwarded to the host ports',
    () async {
      final recording = _RecordingPorts();
      final actions = NativeUpdateHostActions(
        platform: UpdatePlatform.linux,
        ports: recording.ports,
      );
      expect(
        await actions.stageAppImage(
          sourcePath: '/cache/AppImage',
          targetPath: '/opt/SSB_Runner.AppImage',
        ),
        isNotNull,
      );
      expect(recording.copies.single.source, '/cache/AppImage');
      expect(
        recording.copies.single.target,
        startsWith('/opt/SSB_Runner.AppImage.new-'),
      );
      expect(recording.copies.single.modeSource, '/opt/SSB_Runner.AppImage');

      recording.copyResult = false;
      expect(
        await actions.stageAppImage(
          sourcePath: '/cache/AppImage',
          targetPath: '/opt/SSB_Runner.AppImage',
        ),
        isNull,
      );
      expect(await actions.runDetached(const []), isFalse);
      expect(await actions.runDetached(['/bin/sh', '/helper.sh']), isTrue);
      expect(recording.starts.single.executable, '/bin/sh');
      expect(recording.starts.single.args, ['/helper.sh']);
      recording.startResult = false;
      expect(await actions.runDetached(['/bin/sh']), isFalse);
      await actions.requestAppExit();
      expect(recording.exits, 1);
      expect(actions.processId, pid);
    },
  );
}
