import 'package:ssb_runner/update/update_file_store.dart';
import 'package:ssb_runner/update/update_install_model.dart';
import 'package:ssb_runner/update/update_transport.dart';

/// OS actions the update flow needs beyond pure network and file access.
abstract interface class UpdateHostActions {
  /// Opens the release page in the system browser.
  Future<bool> openReleasePage(Uri uri);

  /// Reveals [path] in the system file manager.
  Future<bool> revealFile(String path);

  /// Opens a system installer for [path].
  Future<bool> openInstaller(String path);

  /// Copies [sourcePath] next to [targetPath] and returns the staged path.
  Future<String?> stageAppImage({
    required String sourcePath,
    required String targetPath,
  });

  /// Starts a detached helper command and reports whether launch succeeded.
  Future<bool> runDetached(List<String> command);

  /// Requests a clean application exit.
  Future<void> requestAppExit();

  /// Process id of the running application.
  int get processId;
}

/// Platform bundle consumed by the update controller.
class UpdatePlatformServices {
  const new({
    required this.transport,
    required this.files,
    required this.profile,
    required this.actions,
  });

  final UpdateTransport transport;
  final UpdateFileStore files;
  final InstallProfile profile;
  final UpdateHostActions actions;
}
