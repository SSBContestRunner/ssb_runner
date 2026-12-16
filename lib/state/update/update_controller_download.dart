part of 'update_controller.dart';

void _startUpdateDownload(UpdateController controller) {
  final services = controller._services;
  final candidate = controller.uiState.offer.candidate;
  if (services == null || candidate == null) {
    return;
  }
  if (!_canBeginDownload(controller)) {
    return;
  }
  final target = _downloadAssetFor(controller, candidate);
  if (target == null) {
    return;
  }
  final token = UpdateCancelToken();
  controller._downloadToken = token;
  final job = _DownloadJob(
    epoch: _DownloadEpoch(++controller._downloadEpochCounter),
    token: token,
    target: DownloadTarget(
      target: _targetOf(candidate),
      asset: target.asset,
      manifestSha256: candidate.manifestSha256,
    ),
    candidate: candidate,
  );
  controller
    .._activeJob = job.epoch
    .._emitState(
      offer: UpdateOffer(
        candidate: candidate,
        asset: target.asset,
        selectionStatus: UpdateSelectionStatus.available,
      ),
      transfer: UpdateTransferState(
        phase: UpdatePhase.downloading,
        totalBytes: target.asset.size,
      ),
    );
  unawaited(_runUpdateDownload(controller, job));
}

bool _canBeginDownload(UpdateController controller) {
  if (controller._downloadToken != null) {
    return false;
  }
  final phase = controller.uiState.phase;
  return phase != UpdatePhase.ready && phase != UpdatePhase.installing;
}

({InstallForm form, UpdateAsset asset})? _downloadAssetFor(
  UpdateController controller,
  UpdateCandidate candidate,
) {
  final services = controller._services!;
  final form = detectInstallForm(services.profile);
  final key = assetKeyForForm(form);
  final asset = key == null ? null : candidate.manifest.assetFor(key);
  if (asset == null || installActionFor(form) == null) {
    return null;
  }
  return (form: form, asset: asset);
}

Future<void> _runUpdateDownload(
  UpdateController controller,
  _DownloadJob job,
) async {
  final services = controller._services;
  if (services == null) {
    return;
  }
  final result = await _performDownload(controller, job, services);
  if (!_isCurrentJob(controller, job)) {
    return;
  }
  await _applyDownloadResult(controller, job, result);
}

Future<DownloadResult> _performDownload(
  UpdateController controller,
  _DownloadJob job,
  UpdatePlatformServices services,
) async {
  final asset = job.target.asset;
  final downloader = UpdateDownloader(
    files: services.files,
    transport: services.transport,
    appVersion: controller._installed.version?.core ?? '0.0.0',
  );
  try {
    return await downloader.download(
      target: job.target,
      urls: updateDownloadUrls(
        tag: job.target.target.tag,
        assetName: asset.name,
        mirrorPrefixes: _mirrorList(controller),
      ),
      onProgress: (received, total) =>
          _reportProgress(controller, job, received, total),
      cancel: job.token,
    );
  } on Object {
    return const DownloadResult.failed(UpdateFailure.offline);
  }
}

void _reportProgress(
  UpdateController controller,
  _DownloadJob job,
  int received,
  int total,
) {
  if (!_isCurrentJob(controller, job)) {
    return;
  }
  final phase = total > 0 && received >= total
      ? UpdatePhase.verifying
      : UpdatePhase.downloading;
  controller._emitState(
    transfer: UpdateTransferState(
      phase: phase,
      receivedBytes: received,
      totalBytes: total,
    ),
  );
}

Future<void> _applyDownloadResult(
  UpdateController controller,
  _DownloadJob job,
  DownloadResult result,
) async {
  if (result.status == DownloadStatus.cancelled) {
    _clearDownload(controller);
    _applyCandidatesSelection(controller);
    return;
  }
  final absolutePath = result.absolutePath;
  if (result.status != DownloadStatus.completed || absolutePath == null) {
    _emitDownloadFailure(controller, job, result);
    return;
  }
  await _finishUpdateDownload(controller, job, absolutePath);
}

void _emitDownloadFailure(
  UpdateController controller,
  _DownloadJob job,
  DownloadResult result,
) {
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
      failure: result.failure ?? UpdateFailure.integrity,
    ),
  );
}

bool _isCurrentJob(UpdateController controller, _DownloadJob job) =>
    !controller._disposed &&
    controller.providerRef.mounted &&
    controller._activeJob == job.epoch &&
    !job.token.isCancelled;
