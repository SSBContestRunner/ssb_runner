import 'package:ssb_runner/update/update_asset.dart';
import 'package:ssb_runner/update/update_channel.dart';
import 'package:ssb_runner/update/update_checker.dart';
import 'package:ssb_runner/update/update_errors.dart';
import 'package:ssb_runner/update/update_install_model.dart';
import 'package:ssb_runner/update/update_selection.dart';

/// Phases the home screen and settings panel render.
enum UpdatePhase {
  idle,
  checking,
  upToDate,
  skipped,
  checkFailed,
  available,
  downloading,
  verifying,
  downloadFailed,
  ready,
  installing,
}

/// Startup outcome of a pending installation transaction.
enum UpdateStartupOutcome { none, succeeded, failed }

/// Transfer sub-state of the update controller.
class UpdateTransferState {
  const new({
    this.phase = UpdatePhase.idle,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.failure,
  });

  final UpdatePhase phase;
  final int receivedBytes;
  final int totalBytes;
  final UpdateFailure? failure;

  double get progress =>
      totalBytes <= 0 ? 0 : (receivedBytes / totalBytes).clamp(0, 1);
}

/// Details of a ready-to-install verified package.
class UpdateReadyInfo {
  const new({
    required this.action,
    required this.form,
    required this.assetPath,
  });

  final UpdateInstallAction action;
  final InstallForm form;
  final String assetPath;
}

/// Candidate currently offered on the home screen.
class UpdateOffer {
  const new({this.candidate, this.asset, this.ready, this.selectionStatus});

  final UpdateCandidate? candidate;
  final UpdateAsset? asset;
  final UpdateReadyInfo? ready;
  final UpdateSelectionStatus? selectionStatus;

  bool get hasUpdate => candidate != null;
}

/// Persisted update preferences mirrored into the UI state.
class UpdatePrefs {
  const new({
    this.channel = UpdateChannel.stable,
    this.autoCheck = true,
    this.skippedTag,
    this.customMirror,
  });

  final UpdateChannel channel;
  final bool autoCheck;
  final String? skippedTag;
  final String? customMirror;
}

/// Result and scheduling metadata of the last check.
class UpdateCheckInfo {
  const new({
    this.lastCheckAt = 0,
    this.lastFailure,
    this.checking = false,
    this.startupOutcome = UpdateStartupOutcome.none,
  });

  final int lastCheckAt;
  final UpdateFailure? lastFailure;
  final bool checking;
  final UpdateStartupOutcome startupOutcome;
}

/// Immutable UI state owned by `updateControllerProvider`.
class UpdateUiState {
  const new({
    this.transfer = const UpdateTransferState(),
    this.offer = const UpdateOffer(),
    this.prefs = const UpdatePrefs(),
    this.check = const UpdateCheckInfo(),
  });

  final UpdateTransferState transfer;
  final UpdateOffer offer;
  final UpdatePrefs prefs;
  final UpdateCheckInfo check;

  UpdatePhase get phase => transfer.phase;
}
