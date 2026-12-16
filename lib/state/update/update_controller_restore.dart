part of 'update_controller.dart';

Future<void> _reconcilePendingInstall(UpdateController controller) async {
  final pending = controller._runtime.pendingInstall;
  if (pending == null) {
    return;
  }
  final current = controller._installed.buildNumber;
  if (current == pending.target.buildNumber) {
    controller._startupOutcome = UpdateStartupOutcome.succeeded;
    final downloaded = controller._runtime.downloaded;
    controller._runtime = controller._runtime
        .withPendingInstall(null)
        .withDownloaded(null);
    await _deleteQuietly(controller, downloaded?.relativePath);
  } else if (current == pending.transaction.fromBuild) {
    controller._startupOutcome = UpdateStartupOutcome.failed;
    controller._runtime = controller._runtime.withPendingInstall(null);
  } else {
    controller._runtime = controller._runtime.withPendingInstall(null);
  }
  await _persistState(controller);
}

Future<List<UpdateCandidate>> _restoreCandidates(
  UpdateController controller,
) async {
  final restored = <String, UpdateCandidate>{};
  for (final checkpoint in controller._runtime.channels.values) {
    final proof = checkpoint.verified?.proof;
    if (proof != null) {
      await _restoreProof(controller, proof, restored);
    }
  }
  final downloaded = controller._runtime.downloaded;
  if (downloaded != null) {
    await _restoreProof(controller, downloaded.proof, restored);
  }
  return restored.values.toList()
    ..sort((a, b) => b.manifest.buildNumber.compareTo(a.manifest.buildNumber));
}

Future<void> _restoreProof(
  UpdateController controller,
  CachedProof proof,
  Map<String, UpdateCandidate> restored,
) async {
  final candidate = await restoreCachedCandidate(
    proof: proof,
    trustedKeys: _trustedKeys(controller),
  );
  if (candidate != null) {
    restored[candidate.manifestSha256] = candidate;
  }
}

Future<void> _restoreOffer(UpdateController controller) async {
  final downloaded = controller._runtime.downloaded;
  if (downloaded != null &&
      await _restoreDownloadedOffer(controller, downloaded)) {
    return;
  }
  if (downloaded != null) {
    controller._runtime = controller._runtime.withDownloaded(null);
    await _persistState(controller);
  }
  if (controller._candidates.isNotEmpty) {
    _applyCandidatesSelection(controller);
  }
}

typedef _DownloadedTarget = ({
  InstallForm form,
  UpdateInstallAction action,
  UpdateAssetKey key,
});

_DownloadedTarget? _downloadedTarget(InstallProfile profile) {
  final form = detectInstallForm(profile);
  final action = installActionFor(form);
  final key = assetKeyForForm(form);
  if (action == null || key == null) {
    return null;
  }
  return (form: form, action: action, key: key);
}

Future<bool> _restoreDownloadedOffer(
  UpdateController controller,
  DownloadedRecord record,
) async {
  final services = controller._services;
  if (services == null) {
    return false;
  }
  final target = _downloadedTarget(services.profile);
  if (target == null) {
    return false;
  }
  final candidate = await _verifiedRecordCandidate(
    controller,
    record,
    target.key,
  );
  if (candidate == null) {
    return false;
  }
  final asset = candidate.manifest.assetFor(target.key)!;
  final valid = await verifyStoredAsset(
    files: services.files,
    relativePath: record.relativePath,
    size: asset.size,
    sha256: asset.sha256,
  );
  if (!valid) {
    return false;
  }
  controller._emitState(
    offer: UpdateOffer(
      candidate: candidate,
      asset: asset,
      ready: UpdateReadyInfo(
        action: target.action,
        form: target.form,
        assetPath: services.files.absolutePath(record.relativePath),
      ),
      selectionStatus: UpdateSelectionStatus.available,
    ),
    transfer: UpdateTransferState(
      phase: UpdatePhase.ready,
      receivedBytes: asset.size,
      totalBytes: asset.size,
    ),
  );
  return true;
}

Future<UpdateCandidate?> _verifiedRecordCandidate(
  UpdateController controller,
  DownloadedRecord record,
  UpdateAssetKey key,
) async {
  final candidate = await restoreCachedCandidate(
    proof: record.proof,
    trustedKeys: _trustedKeys(controller),
  );
  if (candidate == null ||
      !_candidateMatchesRecord(controller, candidate, record)) {
    return null;
  }
  final asset = candidate.manifest.assetFor(key);
  if (asset == null || !_assetMatchesRecord(asset, record)) {
    return null;
  }
  return candidate;
}

bool _candidateMatchesRecord(
  UpdateController controller,
  UpdateCandidate candidate,
  DownloadedRecord record,
) {
  final tag = parseReleaseTag(candidate.manifest.tag);
  if (tag == null || !controller._prefs.channel.accepts(tag.kind)) {
    return false;
  }
  final installed = controller._installed.buildNumber ?? 0;
  if (candidate.manifest.buildNumber <= installed) {
    return false;
  }
  return candidate.manifest.tag == record.target.tag;
}

bool _assetMatchesRecord(UpdateAsset asset, DownloadedRecord record) {
  if (asset.name != record.asset.name || asset.sha256 != record.asset.sha256) {
    return false;
  }
  return asset.size == record.asset.size;
}
