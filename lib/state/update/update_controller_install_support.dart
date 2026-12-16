part of 'update_controller.dart';

PendingInstallRecord _pendingRecord(
  UpdateController controller,
  UpdateOffer offer,
  String txId,
  _InstallPlan plan,
) {
  final candidate = offer.candidate!;
  final services = controller._services!;
  return PendingInstallRecord(
    transaction: InstallTransaction(
      txId: txId,
      fromBuild: controller._installed.buildNumber ?? 0,
      installIdentity: installIdentityFor(services.profile),
      startedAt: _nowMs(controller),
    ),
    target: _targetOf(candidate),
    paths: InstallPaths(
      targetPath: plan.targetPath,
      assetPath: offer.ready!.assetPath,
      manifestSha256: candidate.manifestSha256,
      logPath: plan.logPath,
    ),
    phase: 'launched',
  );
}

ReleaseTarget _targetOf(UpdateCandidate candidate) => ReleaseTarget(
  tag: candidate.manifest.tag,
  version: candidate.manifest.version,
  buildNumber: candidate.manifest.buildNumber,
);

CachedProof _proofOf(UpdateCandidate candidate) => CachedProof(
  manifestBase64: base64Encode(candidate.manifestBytes),
  signatureBase64: base64Encode(candidate.signatureBytes),
  manifestSha256: candidate.manifestSha256,
);

class _DownloadJob {
  const new({
    required this.epoch,
    required this.token,
    required this.target,
    required this.candidate,
  });

  final _DownloadEpoch epoch;
  final UpdateCancelToken token;
  final DownloadTarget target;
  final UpdateCandidate candidate;
}

@immutable
class _DownloadEpoch {
  const new(this.value);
  final int value;

  @override
  bool operator ==(Object other) =>
      other is _DownloadEpoch && other.value == value;

  @override
  int get hashCode => value.hashCode;
}

class _InstallPlan {
  const new({required this.command, required this.targetPath, this.logPath});

  final List<String> command;
  final String targetPath;
  final String? logPath;
}
