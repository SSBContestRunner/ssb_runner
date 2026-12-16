part of 'update_downloader.dart';

class _Transfer {
  new({
    required this.downloader,
    required this.target,
    required this.url,
    required this.callbacks,
  });

  final UpdateDownloader downloader;
  final DownloadTarget target;
  final Uri url;
  final ({
    void Function(int received, int total) onProgress,
    UpdateCancelToken cancel,
  })
  callbacks;

  UpdateAsset get asset => target.asset;

  Future<DownloadResult> run(String partPath) async {
    try {
      return await _execute(partPath);
    } on UpdateException catch (error) {
      return await _handleUpdateError(error, partPath);
    } on TimeoutException {
      return const DownloadResult.failed(UpdateFailure.timeout);
    } on FormatException {
      await downloader.files.delete(partPath);
      return const DownloadResult.failed(UpdateFailure.format);
    } on Object catch (error) {
      return DownloadResult.failed(UpdateFailure.offline, '$error');
    }
  }

  Future<DownloadResult> _execute(String partPath) async {
    final existing = await downloader.files.length(partPath);
    final response = await _send(existing);
    final status = response.statusCode;
    if (status == 416) {
      return await _handleRangeNotSatisfiable(partPath, existing);
    }
    if (status != 200 && status != 206) {
      return _statusFailure(status);
    }
    final plan = _planRange(status, existing, response);
    if (plan == null) {
      return await _deleteAndFail(partPath, UpdateFailure.integrity);
    }
    final sink = await downloader.files.openWrite(
      partPath,
      append: status == 206,
    );
    try {
      callbacks.onProgress(plan.start, asset.size);
      final received = await _pump(sink, response, plan.start);
      await sink.close();
      return await _finishTransfer(partPath, plan, received);
    } on Object {
      await sink.close();
      rethrow;
    }
  }

  Future<UpdateHttpResponse> _send(int existing) {
    return downloader.transport
        .send(
          'GET',
          url,
          headers: updateRequestHeaders(
            downloader.appVersion,
            extra: {if (existing > 0) 'range': 'bytes=$existing-'},
          ),
        )
        .timeout(downloader.config.requestTimeout);
  }

  DownloadResult _statusFailure(int status) {
    final failure = status == 404
        ? UpdateFailure.unsupported
        : UpdateFailure.http;
    return DownloadResult.failed(failure, 'HTTP $status');
  }

  Future<DownloadResult> _deleteAndFail(
    String partPath,
    UpdateFailure failure,
  ) async {
    await downloader.files.delete(partPath);
    return DownloadResult.failed(failure);
  }

  Future<DownloadResult> _finishTransfer(
    String partPath,
    _RangePlan plan,
    int received,
  ) async {
    final rangeEnd = plan.rangeEnd;
    if (rangeEnd != null && received != rangeEnd + 1) {
      return await _deleteAndFail(partPath, UpdateFailure.integrity);
    }
    if (received < asset.size) {
      return DownloadResult.failed(
        UpdateFailure.offline,
        'short body $received/${asset.size}',
      );
    }
    return const DownloadResult.completed('');
  }

  Future<DownloadResult> _handleUpdateError(
    UpdateException error,
    String partPath,
  ) async {
    if (error.failure == UpdateFailure.cancelled) {
      return const DownloadResult.cancelled();
    }
    if (error.failure == UpdateFailure.integrity ||
        error.failure == UpdateFailure.format) {
      await downloader.files.delete(partPath);
    }
    return DownloadResult.failed(error.failure, error.message);
  }

  Future<int> _pump(
    UpdateFileSink sink,
    UpdateHttpResponse response,
    int start,
  ) async {
    var received = start;
    final body = cancellableStream(
      response.stream,
      callbacks.cancel,
    ).timeout(downloader.config.stallTimeout);
    await for (final chunk in body) {
      if (received + chunk.length > asset.size) {
        throw const UpdateException(UpdateFailure.integrity, 'oversized body');
      }
      await sink.write(chunk);
      received += chunk.length;
      callbacks.onProgress(received, asset.size);
    }
    return received;
  }

  Future<DownloadResult> _handleRangeNotSatisfiable(
    String partPath,
    int existing,
  ) async {
    if (existing == asset.size &&
        await downloader._isVerified(partPath, asset.size, asset.sha256)) {
      return const DownloadResult.completed('');
    }
    return await _deleteAndFail(partPath, UpdateFailure.integrity);
  }

  _RangePlan? _planRange(
    int status,
    int existing,
    UpdateHttpResponse response,
  ) {
    if (status == 200) {
      return const _RangePlan(start: 0);
    }
    final range = _parseContentRange(response.header('content-range'));
    if (!_validRange(range, existing)) {
      return null;
    }
    return _RangePlan(start: range!.start, rangeEnd: range.end);
  }

  bool _validRange(_ContentRange? range, int existing) {
    if (existing <= 0 || range == null) {
      return false;
    }
    if (range.start != existing || range.total != asset.size) {
      return false;
    }
    return range.end >= range.start;
  }

  _ContentRange? _parseContentRange(String? header) {
    if (header == null) {
      return null;
    }
    final match = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$')
        .firstMatch(header.trim());
    if (match == null) {
      return null;
    }
    final start = int.tryParse(match.group(1)!);
    final end = int.tryParse(match.group(2)!);
    final total = int.tryParse(match.group(3)!);
    if (start == null || end == null || total == null) {
      return null;
    }
    return _ContentRange(start: start, end: end, total: total);
  }
}

class _RangePlan {
  const new({required this.start, this.rangeEnd});

  final int start;
  final int? rangeEnd;
}

class _ContentRange {
  const new({required this.start, required this.end, required this.total});

  final int start;
  final int end;
  final int total;
}
