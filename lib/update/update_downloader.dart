import 'dart:async';

import 'package:ssb_runner/update/update_asset.dart';
import 'package:ssb_runner/update/update_cancel_token.dart';
import 'package:ssb_runner/update/update_download_models.dart';
import 'package:ssb_runner/update/update_errors.dart';
import 'package:ssb_runner/update/update_file_store.dart';
import 'package:ssb_runner/update/update_file_verify.dart';
import 'package:ssb_runner/update/update_transport.dart';

part 'update_downloader_run.dart';
part 'update_downloader_transfer.dart';

/// Resumable, multi-source, digest-verified asset downloader.
class UpdateDownloader {
  const new({
    required this.files,
    required this.transport,
    required this.appVersion,
    this.config = const UpdateDownloadConfig(),
  });

  final UpdateFileStore files;
  final UpdateTransport transport;
  final String appVersion;
  final UpdateDownloadConfig config;

  Future<DownloadResult> download({
    required DownloadTarget target,
    required List<Uri> urls,
    required void Function(int received, int total) onProgress,
    required UpdateCancelToken cancel,
  }) {
    final run = _DownloadRun(
      downloader: this,
      target: target,
      urls: urls,
      callbacks: (onProgress: onProgress, cancel: cancel),
    );
    return run.run();
  }

  String _partPath(DownloadTarget target) {
    final keyId =
        '${target.asset.key.platform.id}-'
        '${target.asset.key.arch.id}-${target.asset.key.kind.id}';
    return 'update/cache/${target.manifestSha256}/'
        '${keyId}_${target.asset.sha256}.part';
  }

  Future<void> _preparePart(String partPath, int expectedSize) async {
    try {
      final existing = await files.length(partPath);
      if (existing > expectedSize) {
        await files.delete(partPath);
      }
    } on Object {
      await files.delete(partPath);
    }
  }

  Future<bool> _isVerified(String path, int size, String sha256) {
    return verifyStoredAsset(
      files: files,
      relativePath: path,
      size: size,
      sha256: sha256,
    );
  }

  Future<void> _promote(String partPath, String finalPath) async {
    try {
      await files.rename(partPath, finalPath);
    } on Object {
      throw const UpdateException(UpdateFailure.disk, 'rename failed');
    }
  }
}
