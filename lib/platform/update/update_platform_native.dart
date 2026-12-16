import 'dart:ffi';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:ssb_runner/platform/update/install_probe.dart';
import 'package:ssb_runner/platform/update/io_update_file_store.dart';
import 'package:ssb_runner/platform/update/io_update_transport.dart';
import 'package:ssb_runner/platform/update/update_host_actions_native.dart';
import 'package:ssb_runner/update/update_install_model.dart';
import 'package:ssb_runner/update/update_platform_services.dart';

/// Creates the native update services once the app is ready.
Future<UpdatePlatformServices?> createUpdatePlatformServices() async {
  final directory = await _resolveRoot();
  final executable = Platform.resolvedExecutable;
  final platform = platformFromOperatingSystem(Platform.operatingSystem);
  final signals = await probeInstallSignals(
    platform: platform,
    executablePath: executable,
    environment: Platform.environment,
    run: Process.run,
  );
  return UpdatePlatformServices(
    transport: IoUpdateTransport(),
    files: IoUpdateFileStore(directory.path),
    profile: InstallProfile(
      host: HostFacts(
        platform: platform,
        arch: archFromAbi(Abi.current().toString()),
        executablePath: executable,
      ),
      signals: signals,
    ),
    actions: NativeUpdateHostActions(platform: platform),
  );
}

Future<Directory> _resolveRoot() async {
  try {
    return await getApplicationSupportDirectory();
  } on Object {
    return Directory.systemTemp;
  }
}
