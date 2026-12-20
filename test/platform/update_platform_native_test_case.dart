import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/update/io_update_file_store.dart';
import 'package:ssb_runner/platform/update/io_update_transport.dart';
import 'package:ssb_runner/platform/update/update_host_actions_native.dart';
import 'package:ssb_runner/platform/update/update_platform_native.dart';
import 'package:ssb_runner/update/update.dart';

void main() {
  test('creates native services from injected host facts', () async {
    final root = Directory.systemTemp.createTempSync('ssb_native_services');
    addTearDown(() => root.deleteSync(recursive: true));
    final runs = <(String, List<String>)>[];
    Future<ProcessResult> run(String executable, List<String> args) async {
      runs.add((executable, args));
      return ProcessResult(0, 0, 'ssb-runner: /opt/ssb_runner/ssb_runner', '');
    }

    final services = await createUpdatePlatformServices(
      host: UpdateNativeHost(
        resolveDirectory: () async => root,
        executablePath: '/opt/ssb_runner/ssb_runner',
        operatingSystem: 'linux',
        environment: const {'APPIMAGE': '/home/me/app.AppImage'},
      ),
      runProcess: run,
      abi: 'linux_x64',
    );
    expect(services, isNotNull);
    final resolved = services!;
    addTearDown(resolved.transport.close);
    expect(resolved.transport, isA<IoUpdateTransport>());
    expect(
      resolved.files,
      isA<IoUpdateFileStore>().having(
        (files) => files.rootPath,
        'rootPath',
        root.path,
      ),
    );
    expect(resolved.profile.host.platform, UpdatePlatform.linux);
    expect(resolved.profile.host.arch, UpdateArch.x64);
    expect(resolved.profile.host.executablePath, '/opt/ssb_runner/ssb_runner');
    expect(resolved.profile.signals.appImagePath, '/home/me/app.AppImage');
    expect(resolved.profile.signals.dpkgOwner, 'ssb-runner');
    expect(runs.single.$1, 'dpkg');
    expect(runs.single.$2, ['-S', '/opt/ssb_runner/ssb_runner']);
    expect(resolved.actions, isA<NativeUpdateHostActions>());
    expect(
      (resolved.actions as NativeUpdateHostActions).platform,
      UpdatePlatform.linux,
    );
  });

  test(
    'falls back to the system temp directory when resolution fails',
    () async {
      final services = await createUpdatePlatformServices(
        host: UpdateNativeHost(
          resolveDirectory: () async => throw StateError('no dir'),
          operatingSystem: 'macos',
        ),
        abi: 'macos_arm64',
      );
      expect(services, isNotNull);
      final resolved = services!;
      addTearDown(resolved.transport.close);
      expect(
        (resolved.files as IoUpdateFileStore).rootPath,
        Directory.systemTemp.path,
      );
      expect(resolved.profile.host.platform, UpdatePlatform.macos);
      expect(resolved.profile.host.arch, UpdateArch.arm64);
      expect(resolved.profile.host.executablePath, Platform.resolvedExecutable);
      expect(
        (resolved.actions as NativeUpdateHostActions).platform,
        UpdatePlatform.macos,
      );
    },
  );
}
