part of 'leaderboard_account_controller.dart';

/// Persists the `hideCallsign` privacy flag after recovery-code re-auth.
Future<bool> _updatePrivacyAccount(
  LeaderboardAccountController c, {
  required bool hideCallsign,
  required String recoveryCode,
}) async {
  final me = _requireSignedIn(c);
  if (me == null) {
    return false;
  }
  try {
    final result = await c.providerRef
        .read(leaderboardApiProvider)
        .updatePrivacy(hideCallsign: hideCallsign, recoveryCode: recoveryCode);
    _emit(
      c,
      _signedInState(c, me.withHideCallsign(hideCallsign: result.hideCallsign)),
    );
    return true;
  } on LeaderboardApiFailure catch (failure) {
    _emitApiFailure(c, failure);
    return false;
  }
}

/// Changes the station callsign and applies the fresh `/me` snapshot.
Future<bool> _changeCallsignAccount(
  LeaderboardAccountController c, {
  required String callsign,
  required String recoveryCode,
}) async {
  if (_requireSignedIn(c) == null) {
    return false;
  }
  try {
    final me = await c.providerRef
        .read(leaderboardApiProvider)
        .changeCallsign(callsign: callsign, recoveryCode: recoveryCode);
    _emit(c, _signedInState(c, me));
    return true;
  } on LeaderboardApiFailure catch (failure) {
    _emitApiFailure(c, failure);
    return false;
  }
}

/// Submits a restricted callsign claim and returns the pending claim.
Future<LeaderboardClaimResult?> _submitClaimAccount(
  LeaderboardAccountController c, {
  required String callsign,
  required String evidenceRef,
}) async {
  if (_requireSignedIn(c) == null) {
    return null;
  }
  try {
    return await c.providerRef
        .read(leaderboardApiProvider)
        .submitClaim(callsign: callsign, evidenceRef: evidenceRef);
  } on LeaderboardApiFailure catch (failure) {
    _emitApiFailure(c, failure);
    return null;
  }
}

/// Schedules account deletion; only `/me` and cancel remain allowed after.
Future<bool> _deleteMeAccount(
  LeaderboardAccountController c,
  String recoveryCode,
) async {
  final me = _requireSession(c);
  if (me == null) {
    return false;
  }
  try {
    final result = await c.providerRef
        .read(leaderboardApiProvider)
        .deleteMe(recoveryCode);
    _emit(
      c,
      LeaderboardAccountState(
        status: LeaderboardAccountStatus.signedIn,
        snapshot: LeaderboardAccountSnapshot(
          me: me,
          pendingDeletion: true,
          purgeAfter: result.purgeAfter,
        ),
        recoveryInfo: c.accountState.recoveryInfo,
      ),
    );
    return true;
  } on LeaderboardApiFailure catch (failure) {
    _emitApiFailure(c, failure);
    return false;
  }
}

/// Cancels a pending deletion, authenticated or with `playerId` + code.
Future<bool> _cancelDeletionAccount(
  LeaderboardAccountController c, {
  required String recoveryCode,
  String? playerId,
}) async {
  final me = _requireSession(c);
  if (me == null) {
    return false;
  }
  try {
    await c.providerRef
        .read(leaderboardApiProvider)
        .cancelDeletion(recoveryCode: recoveryCode, playerId: playerId);
    _emit(
      c,
      LeaderboardAccountState(
        status: LeaderboardAccountStatus.signedIn,
        snapshot: LeaderboardAccountSnapshot(me: me),
        recoveryInfo: c.accountState.recoveryInfo,
      ),
    );
    return true;
  } on LeaderboardApiFailure catch (failure) {
    _emitApiFailure(c, failure);
    return false;
  }
}

/// Hides one run from public boards and `/mine`.
Future<bool> _hideRunAccount(
  LeaderboardAccountController c,
  String runId,
  String recoveryCode,
) => _setRunVisibility(c, runId, recoveryCode, 'hide');

/// Restores a hidden run's public visibility.
Future<bool> _unhideRunAccount(
  LeaderboardAccountController c,
  String runId,
  String recoveryCode,
) => _setRunVisibility(c, runId, recoveryCode, 'unhide');

Future<bool> _setRunVisibility(
  LeaderboardAccountController c,
  String runId,
  String recoveryCode,
  String action,
) async {
  if (_requireSignedIn(c) == null) {
    return false;
  }
  final api = c.providerRef.read(leaderboardApiProvider);
  try {
    if (action == 'hide') {
      await api.hideRun(runId, recoveryCode);
    } else {
      await api.unhideRun(runId, recoveryCode);
    }
    return true;
  } on LeaderboardApiFailure catch (failure) {
    _emitApiFailure(c, failure);
    return false;
  }
}

LeaderboardMe? _requireSession(LeaderboardAccountController c) {
  final state = c.accountState;
  final me = state.me;
  if (state.status != LeaderboardAccountStatus.signedIn || me == null) {
    _emitClientFailure(c, LeaderboardClientFailure.notSignedIn);
    return null;
  }
  return me;
}

/// Privacy, callsign and deletion actions of the account controller.
extension LeaderboardAccountPrivacyActions on LeaderboardAccountController {
  /// Persists `hideCallsign` after recovery-code re-authentication.
  Future<bool> updatePrivacy({
    required bool hideCallsign,
    required String recoveryCode,
  }) => _updatePrivacyAccount(
    this,
    hideCallsign: hideCallsign,
    recoveryCode: recoveryCode,
  );

  /// Changes the station callsign and applies the fresh `/me` snapshot.
  Future<bool> changeCallsign({
    required String callsign,
    required String recoveryCode,
  }) => _changeCallsignAccount(
    this,
    callsign: callsign,
    recoveryCode: recoveryCode,
  );

  /// Submits a restricted callsign claim.
  Future<LeaderboardClaimResult?> submitClaim({
    required String callsign,
    required String evidenceRef,
  }) => _submitClaimAccount(this, callsign: callsign, evidenceRef: evidenceRef);

  /// Schedules account deletion; only `/me` and cancel remain allowed after.
  Future<bool> deleteMe(String recoveryCode) =>
      _deleteMeAccount(this, recoveryCode);

  /// Cancels a pending deletion, authenticated or with `playerId` + code.
  Future<bool> cancelDeletion({
    required String recoveryCode,
    String? playerId,
  }) => _cancelDeletionAccount(
    this,
    recoveryCode: recoveryCode,
    playerId: playerId,
  );

  /// Hides one run from public boards and `/mine`.
  Future<bool> hideRun(String runId, String recoveryCode) =>
      _hideRunAccount(this, runId, recoveryCode);

  /// Restores a hidden run's public visibility.
  Future<bool> unhideRun(String runId, String recoveryCode) =>
      _unhideRunAccount(this, runId, recoveryCode);
}
