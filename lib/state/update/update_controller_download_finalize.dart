part of 'update_controller.dart';

Future<void> _finishUpdateDownload(
  UpdateController controller,
  _DownloadJob job,
  String absolutePath,
) async {
  final services = controller._services;
  if (services == null) {
    return;
  }
  final relativePath = updateCachePath(job.target);
  final valid = await _finishedAssetIsValid(controller, job, relativePath);
  if (!_isCurrentJob(controller, job)) {
    return;
  }
  if (!valid) {
    await _emitDownloadIntegrityFailure(controller, job, relativePath);
    return;
  }
  final resolved = _readyTargetFor(controller, job);
  if (resolved == null) {
    _emitUnsupportedReady(controller);
    return;
  }
  if (!await _recordDownloaded(controller, job, relativePath)) {
    return;
  }
  _clearDownload(controller);
  controller._emitState(
    offer: UpdateOffer(
      candidate: job.candidate,
      asset: job.target.asset,
      ready: UpdateReadyInfo(
        action: resolved.action,
        form: resolved.form,
        assetPath: absolutePath,
      ),
      selectionStatus: UpdateSelectionStatus.available,
    ),
    transfer: UpdateTransferState(
      phase: UpdatePhase.ready,
      receivedBytes: job.target.asset.size,
      totalBytes: job.target.asset.size,
    ),
  );
}

Future<bool> _finishedAssetIsValid(
  UpdateController controller,
  _DownloadJob job,
  String relativePath,
) async {
  final restored = await restoreCachedCandidate(
    proof: _proofOf(job.candidate),
    trustedKeys: _trustedKeys(controller),
  );
  if (restored == null ||
      restored.manifestSha256 != job.candidate.manifestSha256) {
    return false;
  }
  return await verifyStoredAsset(
    files: controller._services!.files,
    relativePath: relativePath,
    size: job.target.asset.size,
    sha256: job.target.asset.sha256,
  );
}

Future<void> _emitDownloadIntegrityFailure(
  UpdateController controller,
  _DownloadJob job,
  String relativePath,
) async {
  await _deleteQuietly(controller, relativePath);
  _clearDownload(controller);
  controller._emitState(
    offer: UpdateOffer(
      candidate: job.candidate,
      asset: job.target.asset,
      selectionStatus: UpdateSelectionStatus.available,
    ),
    transfer: UpdateTransferState(
      phase: UpdatePhase.downloadFailed,
      totalBytes: job.target.asset.size,
      failure: UpdateFailure.integrity,
    ),
  );
}

({InstallForm form, UpdateInstallAction action})? _readyTargetFor(
  UpdateController controller,
  _DownloadJob job,
) {
  final services = controller._services;
  if (services == null) {
    return null;
  }
  final form = detectInstallForm(services.profile);
  final action = installActionFor(form);
  if (action == null || assetKeyForForm(form) == null) {
    return null;
  }
  return (form: form, action: action);
}

void _emitUnsupportedReady(UpdateController controller) {
  _clearDownload(controller);
  controller._emitState(
    offer: const UpdateOffer(
      selectionStatus: UpdateSelectionStatus.unsupported,
    ),
    transfer: const UpdateTransferState(phase: UpdatePhase.upToDate),
  );
}

Future<bool> _recordDownloaded(
  UpdateController controller,
  _DownloadJob job,
  String relativePath,
) async {
  final asset = job.target.asset;
  final record = DownloadedRecord(
    target: _targetOf(job.candidate),
    asset: DownloadedAsset(
      key: updateAssetKeyId(asset.key),
      name: asset.name,
      size: asset.size,
      sha256: asset.sha256,
    ),
    relativePath: relativePath,
    proof: _proofOf(job.candidate),
  );
  final channel = controller._prefs.channel;
  final checkpoint = controller._runtime.checkpoint(channel.id);
  final verified = advanceVerifiedState(checkpoint.verified, job.candidate);
  controller._runtime = controller._runtime
      .withDownloaded(record)
      .withCheckpoint(channel.id, checkpoint.withVerified(verified!));
  await _persistState(controller);
  return _isCurrentJob(controller, job);
}

void _cancelUpdateDownload(UpdateController controller) {
  final token = controller._downloadToken;
  if (token == null) {
    return;
  }
  controller
    .._activeJob = null
    .._downloadToken = null
    .._downloadEpochCounter = controller._downloadEpochCounter + 1;
  token.cancel();
  _applyCandidatesSelection(controller);
}

Future<bool> _revealUpdate(UpdateController controller) async {
  final offer = controller.uiState.offer;
  final ready = offer.ready;
  final services = controller._services;
  if (ready == null ||
      services == null ||
      controller.uiState.phase != UpdatePhase.ready) {
    return false;
  }
  if (ready.action != UpdateInstallAction.revealDmg &&
      ready.action != UpdateInstallAction.revealZip) {
    return false;
  }
  if (!await _verifyReady(controller, offer)) {
    return false;
  }
  return await services.actions.revealFile(ready.assetPath);
}
