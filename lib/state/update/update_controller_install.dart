part of 'update_controller.dart';

Future<bool> _installUpdate(UpdateController controller) async {
  if (controller._installBusy) {
    return false;
  }
  final offer = controller.uiState.offer;
  final services = controller._services;
  if (services == null || !_canInstall(controller, offer)) {
    return false;
  }
  controller._installBusy = true;
  try {
    return await _executeInstall(controller, offer, services);
  } finally {
    controller._installBusy = false;
  }
}

bool _canInstall(UpdateController controller, UpdateOffer offer) {
  final ready = offer.ready;
  if (controller.uiState.phase != UpdatePhase.ready || ready == null) {
    return false;
  }
  return ready.action == UpdateInstallAction.installAndRestart ||
      ready.action == UpdateInstallAction.openInstaller;
}

Future<bool> _executeInstall(
  UpdateController controller,
  UpdateOffer offer,
  UpdatePlatformServices services,
) async {
  if (!await _verifyReady(controller, offer)) {
    _failReady(controller);
    return false;
  }
  final ready = offer.ready!;
  if (ready.action == UpdateInstallAction.openInstaller) {
    return await services.actions.openInstaller(ready.assetPath);
  }
  final barrier = controller.providerRef.read(updateSessionBarrierProvider);
  final savesOk = await barrier();
  if (!controller.providerRef.mounted || !savesOk) {
    return false;
  }
  if (!await _verifyReady(controller, offer)) {
    _failReady(controller);
    return false;
  }
  return await _launchInstall(controller, offer);
}

void _failReady(UpdateController controller) {
  controller._emitState(
    offer: UpdateOffer(
      candidate: controller.uiState.offer.candidate,
      selectionStatus: UpdateSelectionStatus.unsupported,
    ),
    transfer: const UpdateTransferState(
      phase: UpdatePhase.checkFailed,
      failure: UpdateFailure.integrity,
    ),
  );
}

typedef _ReadySnapshot = ({
  UpdatePlatformServices services,
  UpdateCandidate candidate,
  UpdateAsset asset,
  InstallForm form,
});

_ReadySnapshot? _readySnapshot(UpdateController controller, UpdateOffer offer) {
  final services = controller._services;
  final candidate = offer.candidate;
  final ready = offer.ready;
  if (services == null || candidate == null || ready == null) {
    return null;
  }
  final form = detectInstallForm(services.profile);
  if (ready.form != form || installActionFor(form) != ready.action) {
    return null;
  }
  final key = assetKeyForForm(form);
  final asset = key == null ? null : candidate.manifest.assetFor(key);
  if (asset == null || !_candidateAllowed(controller, candidate)) {
    return null;
  }
  return (services: services, candidate: candidate, asset: asset, form: form);
}

bool _candidateAllowed(UpdateController controller, UpdateCandidate candidate) {
  final tag = parseReleaseTag(candidate.manifest.tag);
  if (tag == null || !controller._prefs.channel.accepts(tag.kind)) {
    return false;
  }
  final installed = controller._installed.buildNumber ?? 0;
  return candidate.manifest.buildNumber > installed;
}

Future<bool> _verifyReady(
  UpdateController controller,
  UpdateOffer offer,
) async {
  final snapshot = _readySnapshot(controller, offer);
  if (snapshot == null) {
    return false;
  }
  final candidate = snapshot.candidate;
  final restored = await restoreCachedCandidate(
    proof: _proofOf(candidate),
    trustedKeys: _trustedKeys(controller),
  );
  if (restored == null || restored.manifestSha256 != candidate.manifestSha256) {
    return false;
  }
  final target = DownloadTarget(
    target: _targetOf(candidate),
    asset: snapshot.asset,
    manifestSha256: candidate.manifestSha256,
  );
  return await verifyStoredAsset(
    files: snapshot.services.files,
    relativePath: updateCachePath(target),
    size: snapshot.asset.size,
    sha256: snapshot.asset.sha256,
  );
}

Future<bool> _launchInstall(
  UpdateController controller,
  UpdateOffer offer,
) async {
  final candidate = offer.candidate!;
  final ready = offer.ready!;
  final nowMs = _nowMs(controller);
  final txId = '${_targetOf(candidate).buildNumber}-$nowMs';
  final plan = await _prepareInstallPlan(controller, ready, txId);
  if (plan == null) {
    return false;
  }
  return await _startInstall(controller, offer, txId, plan);
}

Future<_InstallPlan?> _prepareInstallPlan(
  UpdateController controller,
  UpdateReadyInfo ready,
  String txId,
) async {
  final services = controller._services!;
  final targetPath = installTargetPath(services.profile);
  if (ready.form == InstallForm.windowsInno) {
    final logPath = services.files.absolutePath(
      'update/logs/install-$txId.log',
    );
    final command = await _writeWindowsHelper(controller, ready, txId, logPath);
    return _InstallPlan(
      command: command,
      targetPath: targetPath,
      logPath: logPath,
    );
  }
  if (ready.form == InstallForm.linuxAppImage) {
    final command = await _writeAppImageHelper(
      services,
      ready,
      txId,
      targetPath,
    );
    if (command == null) {
      return null;
    }
    return _InstallPlan(command: command, targetPath: targetPath);
  }
  return null;
}

Future<List<String>> _writeWindowsHelper(
  UpdateController controller,
  UpdateReadyInfo ready,
  String txId,
  String logPath,
) async {
  final services = controller._services!;
  final version = controller._installed.version?.core;
  final build = controller._installed.buildNumber;
  await services.files.writeTextAtomic(
    'update/helper/$txId.cmd',
    buildWindowsUpgradeScript((
      pid: services.actions.processId,
      installerPath: ready.assetPath,
      executablePath: services.profile.host.executablePath,
      logPath: logPath,
      expectedProductVersion: version != null && build != null
          ? '$version+$build'
          : null,
    )),
  );
  return upgradeHelperCommand(
    UpdatePlatform.windows,
    services.files.absolutePath('update/helper/$txId.cmd'),
  );
}

Future<List<String>?> _writeAppImageHelper(
  UpdatePlatformServices services,
  UpdateReadyInfo ready,
  String txId,
  String targetPath,
) async {
  final staged = await services.actions.stageAppImage(
    sourcePath: ready.assetPath,
    targetPath: targetPath,
  );
  if (staged == null) {
    return null;
  }
  await services.files.writeTextAtomic(
    'update/helper/$txId.sh',
    buildAppImageUpgradeScript(
      pid: services.actions.processId,
      stagedPath: staged,
      targetPath: targetPath,
      backupPath: '$targetPath.bak-$txId',
    ),
  );
  return upgradeHelperCommand(
    UpdatePlatform.linux,
    services.files.absolutePath('update/helper/$txId.sh'),
  );
}

Future<bool> _startInstall(
  UpdateController controller,
  UpdateOffer offer,
  String txId,
  _InstallPlan plan,
) async {
  final services = controller._services!;
  controller._runtime = controller._runtime.withPendingInstall(
    _pendingRecord(controller, offer, txId, plan),
  );
  await _persistState(controller);
  final started = await services.actions.runDetached(plan.command);
  if (!started) {
    controller._runtime = controller._runtime.withPendingInstall(null);
    await _persistState(controller);
    return false;
  }
  final size = offer.asset?.size ?? 0;
  controller._emitState(
    transfer: UpdateTransferState(
      phase: UpdatePhase.installing,
      receivedBytes: size,
      totalBytes: size,
    ),
  );
  await services.actions.requestAppExit();
  return true;
}
