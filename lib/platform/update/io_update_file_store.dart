import 'dart:async';
import 'dart:io';

import 'package:ssb_runner/update/update_errors.dart';
import 'package:ssb_runner/update/update_file_store.dart';

/// `dart:io` implementation rooted at the application support directory.
class IoUpdateFileStore implements UpdateFileStore {
  new(this.rootPath);

  final String rootPath;

  File _file(String relativePath) {
    final normalized = relativePath.replaceAll('/', Platform.pathSeparator);
    return File('$rootPath${Platform.pathSeparator}$normalized');
  }

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on FileSystemException catch (error) {
      throw UpdateException(UpdateFailure.disk, error.message);
    }
  }

  Future<void> _ensureParent(File file) => file.parent.create(recursive: true);

  @override
  String absolutePath(String relativePath) => _file(relativePath).path;

  @override
  Future<int> length(String relativePath) => _guard(() async {
    final file = _file(relativePath);
    if (!file.existsSync()) {
      return 0;
    }
    return await file.length();
  });

  @override
  Future<String?> readText(String relativePath) => _guard(() async {
    final file = _file(relativePath);
    if (!file.existsSync()) {
      return null;
    }
    return await file.readAsString();
  });

  @override
  Future<void> writeTextAtomic(String relativePath, String content) =>
      _guard(() async {
        final file = _file(relativePath);
        await _ensureParent(file);
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(content, flush: true);
        await _replaceFile(temp, file);
      });

  Future<void> _replaceFile(File temp, File target) async {
    try {
      await temp.rename(target.path);
    } on FileSystemException {
      if (target.existsSync()) {
        await target.delete();
      }
      await temp.rename(target.path);
    }
  }

  @override
  Future<UpdateFileSink> openWrite(
    String relativePath, {
    required bool append,
  }) => _guard(() async {
    final file = _file(relativePath);
    await _ensureParent(file);
    final mode = append ? FileMode.append : FileMode.write;
    return _IoSink(file.openWrite(mode: mode));
  });

  @override
  Future<Stream<List<int>>> openRead(String relativePath) => _guard(() async {
    final file = _file(relativePath);
    if (!file.existsSync()) {
      throw FileSystemException('missing file', file.path);
    }
    return file.openRead();
  });

  @override
  Future<void> rename(String fromRelative, String toRelative) =>
      _guard(() async {
        final source = _file(fromRelative);
        final target = _file(toRelative);
        await _ensureParent(target);
        if (target.existsSync()) {
          await target.delete();
        }
        await source.rename(target.path);
      });

  @override
  Future<void> delete(String relativePath) => _guard(() async {
    final file = _file(relativePath);
    if (file.existsSync()) {
      await file.delete();
    }
  });
}

class _IoSink implements UpdateFileSink {
  new(this._sink);

  final IOSink _sink;
  bool _closed = false;

  @override
  Future<void> write(List<int> chunk) async {
    try {
      _sink.add(chunk);
      await _sink.flush();
    } on FileSystemException catch (error) {
      throw UpdateException(UpdateFailure.disk, error.message);
    }
  }

  @override
  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    try {
      await _sink.close();
    } on FileSystemException catch (error) {
      throw UpdateException(UpdateFailure.disk, error.message);
    }
  }
}
