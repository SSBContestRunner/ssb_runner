part of 'update_downloader.dart';

class _DownloadRun {
  new({
    required this.downloader,
    required this.target,
    required this.urls,
    required this.callbacks,
  });

  final UpdateDownloader downloader;
  final DownloadTarget target;
  final List<Uri> urls;
  final ({
    void Function(int received, int total) onProgress,
    UpdateCancelToken cancel,
  })
  callbacks;

  UpdateFailure? _lastFailure;
  String _lastMessage = '';

  UpdateAsset get _asset => target.asset;

  String get _finalPath => updateCachePath(target);

  Future<DownloadResult> run() async {
    if (urls.isEmpty) {
      return const DownloadResult.failed(UpdateFailure.unsupported);
    }
    if (await _isVerified(_finalPath)) {
      return DownloadResult.completed(
        downloader.files.absolutePath(_finalPath),
      );
    }
    final partPath = downloader._partPath(target);
    await downloader._preparePart(partPath, _asset.size);
    for (var round = 0; round < downloader.config.maxRounds; round++) {
      final result = await _tryRound(partPath);
      if (result != null) {
        return result;
      }
    }
    return DownloadResult.failed(
      _lastFailure ?? UpdateFailure.offline,
      _lastMessage,
    );
  }

  Future<bool> _isVerified(String path) {
    return downloader._isVerified(path, _asset.size, _asset.sha256);
  }

  Future<DownloadResult?> _tryRound(String partPath) async {
    for (final url in urls) {
      if (callbacks.cancel.isCancelled) {
        return const DownloadResult.cancelled();
      }
      final transfer = _Transfer(
        downloader: downloader,
        target: target,
        url: url,
        callbacks: callbacks,
      );
      final result = await transfer.run(partPath);
      final settled = await _settle(result, partPath);
      if (settled != null) {
        return settled;
      }
    }
    return null;
  }

  Future<DownloadResult?> _settle(
    DownloadResult result,
    String partPath,
  ) async {
    if (result.status == DownloadStatus.cancelled) {
      return result;
    }
    if (result.status == DownloadStatus.failed) {
      _remember(result);
      return null;
    }
    if (await _isVerified(partPath)) {
      await downloader._promote(partPath, _finalPath);
      return DownloadResult.completed(
        downloader.files.absolutePath(_finalPath),
      );
    }
    await downloader.files.delete(partPath);
    _lastFailure = UpdateFailure.integrity;
    _lastMessage = '';
    return null;
  }

  void _remember(DownloadResult result) {
    _lastFailure = result.failure ?? _lastFailure;
    _lastMessage = result.message;
  }
}
