import 'dart:ffi';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:ssb_runner/platform/update/install_probe.dart';
import 'package:ssb_runner/platform/update/io_update_file_store.dart';
import 'package:ssb_runner/platform/update/io_update_transport.dart';
import 'package:ssb_runner/platform/update/update_host_actions_native.dart';
import 'package:ssb_runner/update/update_install_model.dart';
import 'package:ssb_runner/update/update_platform_services.dart';

/// Host identity and directory overrides for [createUpdatePlatformServices].
///
/// Fields left null fall back to the real platform read, so production passes
/// nothing and tests inject deterministic values.
class UpdateNativeHost {
  const new({
    this.resolveDirectory = getApplicationSupportDirectory,
    this.executablePath,
    this.operatingSystem,
    this.environment,
  });

  final Future<Directory> Function() resolveDirectory;
  final String? executablePath;
  final String? operatingSystem;
  final Map<String, String>? environment;
}

/// Creates the native update services once the app is ready.
Future<UpdatePlatformServices?> createUpdatePlatformServices({
  UpdateNativeHost host = const UpdateNativeHost(),
  Future<ProcessResult> Function(String, List<String>)? runProcess,
  String? abi,
}) async {
  final directory = await _resolveRoot(host.resolveDirectory);
  final executable = host.executablePath ?? Platform.resolvedExecutable;
  final platform = platformFromOperatingSystem(
    host.operatingSystem ?? Platform.operatingSystem,
  );
  final signals = await probeInstallSignals(
    platform: platform,
    executablePath: executable,
    environment: host.environment ?? Platform.environment,
    run: runProcess ?? Process.run,
  );
  return UpdatePlatformServices(
    transport: IoUpdateTransport(),
    files: IoUpdateFileStore(directory.path),
    profile: InstallProfile(
      host: HostFacts(
        platform: platform,
        arch: archFromAbi(abi ?? Abi.current().toString()),
        executablePath: executable,
      ),
      signals: signals,
    ),
    actions: NativeUpdateHostActions(platform: platform),
  );
}

Future<Directory> _resolveRoot(Future<Directory> Function() resolve) async {
  try {
    return await resolve();
  } on Object {
    return Directory.systemTemp;
  }
}
