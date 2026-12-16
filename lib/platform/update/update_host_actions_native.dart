import 'dart:io';

import 'package:ssb_runner/platform/window/window_geometry.dart';
import 'package:ssb_runner/update/update_asset.dart';
import 'package:ssb_runner/update/update_platform_services.dart';
import 'package:window_manager/window_manager.dart';

/// Process, filesystem and exit ports for host actions, overridable in tests.
class HostProcessPorts {
  const new({
    this.run = _runProcess,
    this.start = _startDetached,
    this.copy = _copyFile,
    this.exit = const HostExitPorts(),
  });

  final Future<ProcessResult> Function(String, List<String>) run;
  final Future<bool> Function(String, List<String>) start;
  final Future<bool> Function(String, String, String) copy;
  final HostExitPorts exit;
}

/// Window lookup and process termination used by the default exit flow.
class HostExitPorts {
  const new({
    this.resolveWindow = resolveCurrentAppWindow,
    this.exitProcess = exit,
  });

  final Window? Function() resolveWindow;
  final void Function(int code) exitProcess;

  Future<void> closeOrExit() async {
    final window = resolveWindow();
    if (window != null) {
      window.close();
      return;
    }
    exitProcess(0);
  }
}

Future<ProcessResult> _runProcess(String executable, List<String> args) =>
    Process.run(executable, args);

Future<bool> _startDetached(String executable, List<String> args) async {
  try {
    await Process.start(executable, args, mode: ProcessStartMode.detached);
    return true;
  } on Object {
    return false;
  }
}

Future<bool> _copyFile(String source, String target, String modeSource) async {
  try {
    await File(source).copy(target);
    final result = await Process.run('chmod', [
      '--reference',
      modeSource,
      target,
    ]);
    if (result.exitCode != 0) {
      await Process.run('chmod', ['+x', target]);
    }
    return true;
  } on Object {
    return false;
  }
}

/// Production host actions using platform commands.
class NativeUpdateHostActions implements UpdateHostActions {
  const new({required this.platform, this.ports = const HostProcessPorts()});

  final UpdatePlatform? platform;
  final HostProcessPorts ports;

  @override
  Future<bool> openReleasePage(Uri uri) {
    if (uri.scheme != 'https' || uri.host.isEmpty) {
      return Future<bool>.syncValue(false);
    }
    final url = uri.toString();
    return switch (platform) {
      UpdatePlatform.macos => ports.start('open', [url]),
      UpdatePlatform.windows => ports.start('cmd', ['/c', 'start', '', url]),
      UpdatePlatform.linux => ports.start('xdg-open', [url]),
      null => Future<bool>.syncValue(false),
    };
  }

  @override
  Future<bool> revealFile(String path) => switch (platform) {
    UpdatePlatform.macos => ports.start('open', ['-R', path]),
    UpdatePlatform.windows => ports.start('explorer.exe', ['/select,$path']),
    UpdatePlatform.linux => ports.start('xdg-open', [_parentOf(path)]),
    null => Future<bool>.syncValue(false),
  };

  @override
  Future<bool> openInstaller(String path) => switch (platform) {
    UpdatePlatform.linux => ports.start('xdg-open', [path]),
    UpdatePlatform.macos => ports.start('open', [path]),
    UpdatePlatform.windows => ports.start('cmd', ['/c', 'start', '', path]),
    null => Future<bool>.syncValue(false),
  };

  @override
  Future<String?> stageAppImage({
    required String sourcePath,
    required String targetPath,
  }) async {
    final staged = '$targetPath.new-${DateTime.now().microsecondsSinceEpoch}';
    final copied = await ports.copy(sourcePath, staged, targetPath);
    return copied ? staged : null;
  }

  @override
  Future<bool> runDetached(List<String> command) {
    if (command.isEmpty) {
      return Future<bool>.syncValue(false);
    }
    return ports.start(command.first, command.sublist(1));
  }

  @override
  Future<void> requestAppExit() => ports.exit.closeOrExit();

  @override
  int get processId => pid;
}

String _parentOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash <= 0 ? '.' : path.substring(0, slash);
}
