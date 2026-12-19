import 'dart:io';
import 'dart:typed_data';

/// Filesystem seams for the Windows DPAPI credential file.
///
/// Defaults use `dart:io`; tests inject in-memory implementations or point the
/// defaults at a temporary directory.
class CredentialFilePorts {
  const new({
    this.ensureParent = _ensureParentDirectory,
    this.read = _readFileOrNull,
    this.write = _writeFileBytes,
    this.delete = _deleteFileIfExists,
  });

  final Future<void> Function(String path) ensureParent;
  final Future<Uint8List?> Function(String path) read;
  final Future<void> Function(String path, List<int> bytes) write;
  final Future<void> Function(String path) delete;
}

Future<void> _ensureParentDirectory(String path) async {
  await File(path).parent.create(recursive: true);
}

Future<Uint8List?> _readFileOrNull(String path) async {
  final file = File(path);
  if (!file.existsSync()) {
    return null;
  }
  return await file.readAsBytes();
}

Future<void> _writeFileBytes(String path, List<int> bytes) async {
  await File(path).writeAsBytes(bytes, flush: true);
}

Future<void> _deleteFileIfExists(String path) async {
  final file = File(path);
  if (file.existsSync()) {
    await file.delete();
  }
}
