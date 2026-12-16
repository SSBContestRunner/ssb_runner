part of 'update_controller.dart';

Future<void> _checkUpdate(UpdateController controller, {required bool manual}) {
  final existing = controller._checkInFlight;
  if (existing != null) {
    return existing;
  }
  final future = _runUpdateCheck(controller, manual: manual);
  controller._checkInFlight = future;
  return future.whenComplete(() {
    if (identical(controller._checkInFlight, future)) {
      controller._checkInFlight = null;
    }
  });
}

Future<void> _runUpdateCheck(
  UpdateController controller, {
  required bool manual,
}) async {
  if (controller._services == null) {
    if (!controller._started) {
      await controller.start();
    }
    return;
  }
  final services = controller._services!;
  final channel = controller._prefs.channel;
  if (!manual && !_shouldAutoCheckNow(controller, channel)) {
    return;
  }
  _markChecking(controller);
  final result = await _performCheck(controller, services);
  if (!controller.providerRef.mounted || controller._disposed) {
    return;
  }
  await _applyCheckResult(controller, result);
}

void _markChecking(UpdateController controller) {
  final check = controller.uiState.check;
  controller._emitState(
    check: UpdateCheckInfo(
      lastCheckAt: check.lastCheckAt,
      lastFailure: check.lastFailure,
      checking: true,
      startupOutcome: check.startupOutcome,
    ),
  );
}

Future<UpdateCheckResult> _performCheck(
  UpdateController controller,
  UpdatePlatformServices services,
) async {
  final checker = UpdateChecker(
    transport: services.transport,
    config: UpdateSourceConfig(
      appVersion: controller._installed.version?.core ?? '0.0.0',
      trustedKeys: _trustedKeys(controller),
      mirrorPrefixes: _mirrorList(controller),
    ),
  );
  try {
    return await checker.check();
  } on Object {
    return const UpdateCheckResult(
      candidates: [],
      complete: false,
      failure: UpdateFailure.offline,
    );
  }
}

bool _shouldAutoCheckNow(UpdateController controller, UpdateChannel channel) {
  final schedule = controller._runtime.checkpoint(channel.id).schedule;
  return shouldAutoCheck(nowMs: _nowMs(controller), schedule: schedule);
}

void _scheduleNext(UpdateController controller) {
  controller._timer?.cancel();
  controller._timer = null;
  final services = controller._services;
  if (services == null ||
      controller._disposed ||
      !controller._prefs.autoCheck) {
    return;
  }
  final schedule = controller._runtime
      .checkpoint(controller._prefs.channel.id)
      .schedule;
  final delay = nextAutoCheckDelay(
    nowMs: _nowMs(controller),
    schedule: schedule,
  );
  controller._timer = Timer(delay, () {
    if (!controller._disposed && controller.providerRef.mounted) {
      unawaited(controller.check());
    }
  });
}

void _setUpdateChannel(UpdateController controller, UpdateChannel channel) {
  if (controller._prefs.channel == channel) {
    return;
  }
  controller._settings?.updateChannel = channel;
  controller._prefs = UpdatePrefs(
    channel: channel,
    autoCheck: controller._prefs.autoCheck,
    skippedTag: controller._prefs.skippedTag,
    customMirror: controller._prefs.customMirror,
  );
  _cancelActiveDownload(controller);
  final wasReady = controller.uiState.phase == UpdatePhase.ready;
  if (wasReady && _keepsReady(controller.uiState.offer, channel)) {
    controller._emitState(prefs: controller._prefs);
    _scheduleNext(controller);
    return;
  }
  if (wasReady) {
    controller._emitState(
      prefs: controller._prefs,
      offer: const UpdateOffer(),
      transfer: const UpdateTransferState(),
    );
  } else {
    controller._emitState(prefs: controller._prefs);
  }
  _applyCandidatesSelection(controller);
  _scheduleNext(controller);
}

bool _keepsReady(UpdateOffer offer, UpdateChannel channel) {
  final candidate = offer.candidate;
  if (offer.ready == null || candidate == null) {
    return false;
  }
  final tag = parseReleaseTag(candidate.manifest.tag);
  return tag != null && channel.accepts(tag.kind);
}

void _setUpdateAutoCheck(UpdateController controller, {required bool value}) {
  if (controller._prefs.autoCheck == value) {
    return;
  }
  controller._settings?.updateAutoCheck = value;
  controller._prefs = UpdatePrefs(
    channel: controller._prefs.channel,
    autoCheck: value,
    skippedTag: controller._prefs.skippedTag,
    customMirror: controller._prefs.customMirror,
  );
  controller._emitState(prefs: controller._prefs);
  _scheduleNext(controller);
}

void _setUpdateMirror(UpdateController controller, String? raw) {
  final parsed = raw == null ? null : parseUpdateMirrorPrefix(raw);
  final normalized = parsed?.toString();
  controller._settings?.updateCustomMirror = normalized;
  controller._prefs = UpdatePrefs(
    channel: controller._prefs.channel,
    autoCheck: controller._prefs.autoCheck,
    skippedTag: controller._prefs.skippedTag,
    customMirror: normalized,
  );
  controller._emitState(prefs: controller._prefs);
}

void _skipUpdateCurrent(UpdateController controller) {
  final candidate = controller.uiState.offer.candidate;
  if (candidate == null) {
    return;
  }
  final tag = candidate.manifest.tag;
  controller._settings?.updateSkippedTag = tag;
  controller._prefs = UpdatePrefs(
    channel: controller._prefs.channel,
    autoCheck: controller._prefs.autoCheck,
    skippedTag: tag,
    customMirror: controller._prefs.customMirror,
  );
  controller._emitState(
    prefs: controller._prefs,
    offer: UpdateOffer(
      candidate: candidate,
      selectionStatus: UpdateSelectionStatus.skipped,
    ),
    transfer: const UpdateTransferState(phase: UpdatePhase.skipped),
  );
}

void _consumeUpdateStartup(UpdateController controller) {
  final check = controller.uiState.check;
  if (check.startupOutcome == UpdateStartupOutcome.none) {
    return;
  }
  controller._emitState(
    check: UpdateCheckInfo(
      lastCheckAt: check.lastCheckAt,
      lastFailure: check.lastFailure,
      checking: check.checking,
    ),
  );
}

Future<bool> _openUpdateReleasePage(UpdateController controller) async {
  final services = controller._services;
  if (services == null) {
    return false;
  }
  final candidate = controller.uiState.offer.candidate;
  final uri = candidate == null
      ? Uri.https('github.com', '/$updateRepository/releases')
      : updateReleasePageUri(candidate.manifest.tag);
  return await services.actions.openReleasePage(uri);
}

void _cancelActiveDownload(UpdateController controller) {
  final token = controller._downloadToken;
  if (token != null) {
    _clearDownload(controller);
    token.cancel();
  }
}
