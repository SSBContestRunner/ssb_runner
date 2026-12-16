import 'package:ssb_runner/update/update_proof.dart';

/// Identity of a release build.
class ReleaseTarget {
  const new({
    required this.tag,
    required this.version,
    required this.buildNumber,
  });

  final String tag;
  final String version;
  final int buildNumber;

  Map<String, Object?> toJson() => {
    'tag': tag,
    'version': version,
    'buildNumber': buildNumber,
  };

  static ReleaseTarget? fromJson(Object? raw) {
    if (raw is! Map<String, Object?>) {
      return null;
    }
    final tag = raw['tag'];
    final version = raw['version'];
    final build = raw['buildNumber'];
    if (tag is! String || version is! String || build is! int || build <= 0) {
      return null;
    }
    return ReleaseTarget(tag: tag, version: version, buildNumber: build);
  }
}

/// Verified asset metadata recorded for a completed download.
class DownloadedAsset {
  const new({
    required this.key,
    required this.name,
    required this.size,
    required this.sha256,
  });

  final String key;
  final String name;
  final int size;
  final String sha256;

  Map<String, Object?> toJson() => {
    'key': key,
    'name': name,
    'size': size,
    'sha256': sha256,
  };

  static DownloadedAsset? fromJson(Object? raw) {
    if (raw is! Map<String, Object?>) {
      return null;
    }
    final key = raw['key'];
    final name = raw['name'];
    final size = raw['size'];
    final sha = raw['sha256'];
    if (key is! String || name is! String || sha is! String) {
      return null;
    }
    if (size is! int || size <= 0) {
      return null;
    }
    return DownloadedAsset(key: key, name: name, size: size, sha256: sha);
  }
}

/// Record of the last fully downloaded and verified package.
class DownloadedRecord {
  const new({
    required this.target,
    required this.asset,
    required this.relativePath,
    required this.proof,
  });

  final ReleaseTarget target;
  final DownloadedAsset asset;
  final String relativePath;
  final CachedProof proof;

  Map<String, Object?> toJson() => {
    'target': target.toJson(),
    'asset': asset.toJson(),
    'path': relativePath,
    ...proof.toJson(),
  };

  static DownloadedRecord? fromJson(Object? raw) {
    if (raw is! Map<String, Object?>) {
      return null;
    }
    final target = ReleaseTarget.fromJson(raw['target']);
    final asset = DownloadedAsset.fromJson(raw['asset']);
    final path = raw['path'];
    final proof = CachedProof.fromJson(raw);
    if (target == null || asset == null || path is! String || proof == null) {
      return null;
    }
    return DownloadedRecord(
      target: target,
      asset: asset,
      relativePath: path,
      proof: proof,
    );
  }
}

/// Identity and start information of one installation transaction.
class InstallTransaction {
  const new({
    required this.txId,
    required this.fromBuild,
    required this.installIdentity,
    required this.startedAt,
  });

  final String txId;
  final int fromBuild;
  final String installIdentity;
  final int startedAt;

  Map<String, Object?> toJson() => {
    'txId': txId,
    'fromBuild': fromBuild,
    'installIdentity': installIdentity,
    'startedAt': startedAt,
  };

  static InstallTransaction? fromJson(Object? raw) {
    if (raw is! Map<String, Object?>) {
      return null;
    }
    final txId = raw['txId'];
    final from = raw['fromBuild'];
    final identity = raw['installIdentity'];
    final startedAt = raw['startedAt'];
    if (txId is! String ||
        from is! int ||
        identity is! String ||
        startedAt is! int) {
      return null;
    }
    return InstallTransaction(
      txId: txId,
      fromBuild: from,
      installIdentity: identity,
      startedAt: startedAt,
    );
  }
}

/// Paths and digests involved in a pending installation.
class InstallPaths {
  const new({
    required this.targetPath,
    required this.assetPath,
    required this.manifestSha256,
    this.logPath,
  });

  final String targetPath;
  final String assetPath;
  final String manifestSha256;
  final String? logPath;

  Map<String, Object?> toJson() => {
    'targetPath': targetPath,
    'assetPath': assetPath,
    'manifestSha256': manifestSha256,
    'logPath': logPath,
  };

  static InstallPaths? fromJson(Object? raw) {
    if (raw is! Map<String, Object?>) {
      return null;
    }
    final target = raw['targetPath'];
    final asset = raw['assetPath'];
    final digest = raw['manifestSha256'];
    final log = raw['logPath'];
    if (target is! String || asset is! String || digest is! String) {
      return null;
    }
    if (log != null && log is! String) {
      return null;
    }
    return InstallPaths(
      targetPath: target,
      assetPath: asset,
      manifestSha256: digest,
      logPath: log as String?,
    );
  }
}

/// Pending-install marker written atomically before the helper is launched.
class PendingInstallRecord {
  const new({
    required this.transaction,
    required this.target,
    required this.paths,
    required this.phase,
  });

  final InstallTransaction transaction;
  final ReleaseTarget target;
  final InstallPaths paths;
  final String phase;

  Map<String, Object?> toJson() => {
    'transaction': transaction.toJson(),
    'target': target.toJson(),
    'paths': paths.toJson(),
    'phase': phase,
  };

  static PendingInstallRecord? fromJson(Object? raw) {
    if (raw is! Map<String, Object?>) {
      return null;
    }
    final transaction = InstallTransaction.fromJson(raw['transaction']);
    final target = ReleaseTarget.fromJson(raw['target']);
    final paths = InstallPaths.fromJson(raw['paths']);
    final phase = raw['phase'];
    if (transaction == null ||
        target == null ||
        paths == null ||
        phase is! String) {
      return null;
    }
    return PendingInstallRecord(
      transaction: transaction,
      target: target,
      paths: paths,
      phase: phase,
    );
  }
}
