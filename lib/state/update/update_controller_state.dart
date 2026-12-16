part of 'update_controller.dart';

int _nowMs(UpdateController controller) =>
    controller.providerRef.read(updateClockProvider)().millisecondsSinceEpoch;

List<String> _mirrorList(UpdateController controller) {
  final parsed = parseUpdateMirrorPrefix(controller._prefs.customMirror ?? '');
  return [if (parsed != null) parsed.toString()];
}

List<TrustedUpdateKey> _trustedKeys(UpdateController controller) =>
    controller.providerRef.read(updateTrustedKeysProvider);

extension UpdateControllerEmit on UpdateController {
  void _emitState({
    UpdateTransferState? transfer,
    UpdateOffer? offer,
    UpdatePrefs? prefs,
    UpdateCheckInfo? check,
  }) {
    if (_disposed || !providerRef.mounted) {
      return;
    }
    final current = uiState;
    uiState = UpdateUiState(
      transfer: transfer ?? current.transfer,
      offer: offer ?? current.offer,
      prefs: prefs ?? current.prefs,
      check: check ?? current.check,
    );
  }
}

Future<void> _startUpdate(UpdateController controller) async {
  if (controller._started) {
    return;
  }
  controller._started = true;
  try {
    final settings = controller.providerRef.read(appSettingsProvider);
    controller._settings = settings;
    final services = await controller.providerRef.read(
      updatePlatformServicesProvider.future,
    );
    if (services == null || !controller.providerRef.mounted) {
      return;
    }
    controller
      .._services = services
      .._store = UpdateStateStore(services.files);
    controller._runtime = await controller._store!.load();
    controller._installed = controller.providerRef.read(
      updateInstalledProvider,
    );
    controller._prefs = UpdatePrefs(
      channel: settings.updateChannel,
      autoCheck: settings.updateAutoCheck,
      skippedTag: settings.updateSkippedTag,
      customMirror: settings.updateCustomMirror,
    );
    await _reconcilePendingInstall(controller);
    controller._candidates = await _restoreCandidates(controller);
    controller._emitState(
      prefs: controller._prefs,
      check: UpdateCheckInfo(
        startupOutcome: controller._startupOutcome,
        lastCheckAt: controller._runtime
            .checkpoint(controller._prefs.channel.id)
            .schedule
            .lastCheckAt,
      ),
    );
    await _restoreOffer(controller);
    _scheduleNext(controller);
  } on Object {
    // Update checks must never prevent the app from being usable.
  }
}

Future<void> _deleteQuietly(
  UpdateController controller,
  String? relativePath,
) async {
  final services = controller._services;
  if (relativePath == null || services == null) {
    return;
  }
  try {
    await services.files.delete(relativePath);
  } on Object {
    // Cleanup is best effort.
  }
}

void _applyCandidatesSelection(UpdateController controller) {
  final channel = controller._prefs.channel;
  final checkpoint = controller._runtime.checkpoint(channel.id);
  final selection = selectUpdate(
    UpdateCheckResult(candidates: controller._candidates, complete: true),
    UpdateSelectionContext(
      channel: channel,
      installed: controller._installed,
      skippedTag: controller._prefs.skippedTag,
      verified: checkpoint.verified,
    ),
  );
  _emitSelection(controller, selection);
}

void _emitSelection(UpdateController controller, UpdateSelection selection) {
  final candidate = selection.candidate;
  if (selection.status == UpdateSelectionStatus.available &&
      candidate != null) {
    final offer = _offerForAvailable(controller, candidate);
    if (offer != null) {
      controller._emitState(
        offer: offer,
        transfer: UpdateTransferState(
          phase: UpdatePhase.available,
          totalBytes: offer.asset!.size,
        ),
      );
      return;
    }
  }
  if (selection.status == UpdateSelectionStatus.skipped && candidate != null) {
    controller._emitState(
      offer: UpdateOffer(
        candidate: candidate,
        selectionStatus: UpdateSelectionStatus.skipped,
      ),
      transfer: const UpdateTransferState(phase: UpdatePhase.skipped),
    );
    return;
  }
  final failed =
      selection.status == UpdateSelectionStatus.conflict ||
      selection.status == UpdateSelectionStatus.integrityFailed ||
      selection.status == UpdateSelectionStatus.incomplete;
  controller._emitState(
    offer: UpdateOffer(selectionStatus: selection.status),
    transfer: UpdateTransferState(
      phase: failed ? UpdatePhase.checkFailed : UpdatePhase.upToDate,
      failure: selection.error,
    ),
  );
}

UpdateOffer? _offerForAvailable(
  UpdateController controller,
  UpdateCandidate candidate,
) {
  final services = controller._services;
  if (services == null) {
    return null;
  }
  final form = detectInstallForm(services.profile);
  final key = assetKeyForForm(form);
  if (key == null) {
    return null;
  }
  final asset = candidate.manifest.assetFor(key);
  if (asset == null || installActionFor(form) == null) {
    return null;
  }
  return UpdateOffer(
    candidate: candidate,
    asset: asset,
    selectionStatus: UpdateSelectionStatus.available,
  );
}

Future<void> _persistState(UpdateController controller) async {
  try {
    await controller._store?.save(controller._runtime);
  } on Object {
    // State persistence failures leave the in-memory state intact.
  }
}

void _clearDownload(UpdateController controller) {
  controller
    .._downloadToken = null
    .._activeJob = null;
}
