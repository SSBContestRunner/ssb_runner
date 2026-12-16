part of 'update_controller.dart';

Future<void> _applyCheckResult(
  UpdateController controller,
  UpdateCheckResult result,
) async {
  final success = result.complete && result.failure == null;
  final failure =
      result.failure ?? (result.complete ? null : UpdateFailure.offline);
  final channel = controller._prefs.channel;
  final selection = _selectionFor(controller, result, channel);
  _recordCheck(controller, result, channel, success: success);
  await _persistState(controller);
  if (!controller.providerRef.mounted || controller._disposed) {
    return;
  }
  _emitCheckOutcome(controller, selection, failure: failure, success: success);
  _scheduleNext(controller);
}

UpdateSelection _selectionFor(
  UpdateController controller,
  UpdateCheckResult result,
  UpdateChannel channel,
) {
  final checkpoint = controller._runtime.checkpoint(channel.id);
  return selectUpdate(
    result,
    UpdateSelectionContext(
      channel: channel,
      installed: controller._installed,
      skippedTag: controller._prefs.skippedTag,
      verified: checkpoint.verified,
    ),
  );
}

void _recordCheck(
  UpdateController controller,
  UpdateCheckResult result,
  UpdateChannel channel, {
  required bool success,
}) {
  final nowMs = _nowMs(controller);
  final checkpoint = controller._runtime.checkpoint(channel.id);
  final schedule = success
      ? recordCheckSuccess(checkpoint.schedule, nowMs)
      : recordCheckFailure(checkpoint.schedule, nowMs);
  var next = controller._runtime.withCheckpoint(
    channel.id,
    checkpoint.withSchedule(schedule),
  );
  if (success) {
    controller._candidates = result.candidates;
    next = _advanceChannels(next, result.candidates);
  }
  controller._runtime = next;
}

void _emitCheckOutcome(
  UpdateController controller,
  UpdateSelection selection, {
  required bool success,
  required UpdateFailure? failure,
}) {
  final check = controller.uiState.check;
  final info = UpdateCheckInfo(
    lastCheckAt: success ? _nowMs(controller) : check.lastCheckAt,
    lastFailure: failure,
    startupOutcome: check.startupOutcome,
  );
  final keepReady =
      controller.uiState.phase == UpdatePhase.ready ||
      controller.uiState.phase == UpdatePhase.installing;
  if (!success && !keepReady) {
    controller._emitState(
      check: info,
      offer: UpdateOffer(selectionStatus: selection.status),
      transfer: UpdateTransferState(
        phase: UpdatePhase.checkFailed,
        failure: failure,
      ),
    );
    return;
  }
  controller._emitState(check: info);
  if (success && !keepReady) {
    _emitSelection(controller, selection);
  }
}

UpdateRuntimeState _advanceChannels(
  UpdateRuntimeState runtime,
  List<UpdateCandidate> candidates,
) {
  var next = runtime;
  for (final channel in UpdateChannel.values) {
    final checkpoint = next.checkpoint(channel.id);
    final highest = _highestForChannel(candidates, channel);
    if (highest == null) {
      continue;
    }
    final verified = advanceVerifiedState(checkpoint.verified, highest);
    if (verified != checkpoint.verified) {
      next = next.withCheckpoint(
        channel.id,
        checkpoint.withVerified(verified!),
      );
    }
  }
  return next;
}

UpdateCandidate? _highestForChannel(
  List<UpdateCandidate> candidates,
  UpdateChannel channel,
) {
  UpdateCandidate? highest;
  for (final candidate in candidates) {
    final tag = parseReleaseTag(candidate.manifest.tag);
    if (tag == null || !channel.accepts(tag.kind)) {
      continue;
    }
    if (highest == null ||
        candidate.manifest.buildNumber > highest.manifest.buildNumber) {
      highest = candidate;
    }
  }
  return highest;
}
