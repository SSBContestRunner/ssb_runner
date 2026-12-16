import 'package:ssb_runner/update/update_asset.dart';
import 'package:ssb_runner/update/update_errors.dart';
import 'package:ssb_runner/update/update_records.dart';

enum DownloadStatus { completed, cancelled, failed }

/// Result of one user-initiated download.
class DownloadResult {
  const new _({
    required this.status,
    this.absolutePath,
    this.failure,
    this.message = '',
  });

  const new completed(String path)
    : this._(status: DownloadStatus.completed, absolutePath: path);

  const new cancelled()
    : this._(
        status: DownloadStatus.cancelled,
        failure: UpdateFailure.cancelled,
      );

  const new failed(UpdateFailure failure, [String message = ''])
    : this._(status: DownloadStatus.failed, failure: failure, message: message);

  final DownloadStatus status;
  final String? absolutePath;
  final UpdateFailure? failure;
  final String message;
}

/// Snapshot of one manifest asset to download.
class DownloadTarget {
  const new({
    required this.target,
    required this.asset,
    required this.manifestSha256,
  });

  final ReleaseTarget target;
  final UpdateAsset asset;
  final String manifestSha256;
}

/// Timeout and retry bounds for asset transfers.
class UpdateDownloadConfig {
  const new({
    this.maxRounds = 3,
    this.requestTimeout = const Duration(seconds: 10),
    this.stallTimeout = const Duration(seconds: 10),
  });

  final int maxRounds;
  final Duration requestTimeout;
  final Duration stallTimeout;
}
