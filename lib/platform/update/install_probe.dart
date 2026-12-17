import 'dart:io';

import 'package:ssb_runner/update/update_asset.dart';
import 'package:ssb_runner/update/update_install_model.dart';

const String _innoAppId = '367C747B-BCE1-4BB0-B8DD-F402E9056B64';

String? parseInnoInstallLocation(String output) {
  final match = RegExp(r'REG_SZ\s+(.+)$', multiLine: true).firstMatch(output);
  if (match == null) {
    return null;
  }
  return match.group(1)?.trim();
}

String? parseDpkgOwner(String output) {
  for (final line in output.split('\n')) {
    final separator = line.indexOf(':');
    if (separator <= 0) {
      continue;
    }
    final owner = line.substring(0, separator).trim();
    if (owner.isEmpty || owner.contains(' ')) {
      continue;
    }
    return owner;
  }
  return null;
}

UpdatePlatform? platformFromOperatingSystem(String os) => switch (os) {
  'windows' => UpdatePlatform.windows,
  'linux' => UpdatePlatform.linux,
  'macos' => UpdatePlatform.macos,
  _ => null,
};

UpdateArch? archFromAbi(String abi) {
  if (abi.endsWith('_x64')) return UpdateArch.x64;
  if (abi.endsWith('_arm64')) return UpdateArch.arm64;
  return null;
}

Future<InstallSignals> probeInstallSignals({
  required UpdatePlatform? platform,
  required String executablePath,
  required Map<String, String> environment,
  required Future<ProcessResult> Function(String, List<String>) run,
}) async {
  switch (platform) {
    case UpdatePlatform.windows:
      return InstallSignals(innoInstallDir: await _probeInno(run));
    case UpdatePlatform.linux:
      return InstallSignals(
        appImagePath: environment['APPIMAGE'],
        dpkgOwner: await _probeDpkg(run, executablePath),
      );
    case UpdatePlatform.macos || null:
      return const InstallSignals();
  }
}

Future<String?> _probeInno(
  Future<ProcessResult> Function(String, List<String>) run,
) async {
  try {
    const uninstallRoot =
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\';
    final result = await run('reg', [
      'query',
      '$uninstallRoot${_innoAppId}_is1',
      '/v',
      'InstallLocation',
    ]);
    if (result.exitCode != 0) {
      return null;
    }
    return parseInnoInstallLocation(result.stdout.toString());
  } on Object {
    return null;
  }
}

Future<String?> _probeDpkg(
  Future<ProcessResult> Function(String, List<String>) run,
  String executablePath,
) async {
  try {
    final result = await run('dpkg', ['-S', executablePath]);
    if (result.exitCode != 0) {
      return null;
    }
    return parseDpkgOwner(result.stdout.toString());
  } on Object {
    return null;
  }
}
