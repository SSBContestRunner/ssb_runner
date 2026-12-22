part of 'leaderboard_account_controller.dart';

/// Loads stored credentials (desktop) or calls `/me` (Web cookie session).
Future<void> _refreshAccount(LeaderboardAccountController c) async {
  _emit(
    c,
    LeaderboardAccountState(
      status: LeaderboardAccountStatus.loading,
      snapshot: c.accountState.snapshot,
      failure: c.accountState.failure,
      recoveryInfo: c.accountState.recoveryInfo,
    ),
  );
  final endpoint = c.providerRef.read(leaderboardEndpointProvider);
  if (endpoint == null) {
    _emit(
      c,
      LeaderboardAccountState(
        status: LeaderboardAccountStatus.unavailable,
        snapshot: const LeaderboardAccountSnapshot(),
        failure: _clientFailure(LeaderboardClientFailure.endpointNotConfigured),
        recoveryInfo: c.accountState.recoveryInfo,
      ),
    );
    return;
  }
  if (endpoint.usesCookies) {
    await _loadProfile(c);
    return;
  }
  final vault = c.providerRef.read(leaderboardCredentialVaultProvider);
  try {
    await vault.load();
  } on LeaderboardCredentialStoreUnavailable {
    _emitStoreUnavailable(
      c,
      LeaderboardClientFailure.credentialStorageUnavailable,
    );
    return;
  }
  if (vault.credentials == null || vault.token == null) {
    _emit(
      c,
      LeaderboardAccountState(
        status: LeaderboardAccountStatus.signedOut,
        snapshot: const LeaderboardAccountSnapshot(),
        recoveryInfo: c.accountState.recoveryInfo,
      ),
    );
    return;
  }
  await _loadProfile(c);
}

/// Registers a fresh anonymous player via challenge, PoW and `POST /players`.
Future<bool> _registerAccount(
  LeaderboardAccountController c, {
  required String callsign,
  String purpose = 'standard',
  String? turnstileToken,
}) async {
  if (c.accountState.me != null) {
    _emitClientFailure(c, LeaderboardClientFailure.alreadySignedIn);
    return false;
  }
  final api = c.providerRef.read(leaderboardApiProvider);
  try {
    final challenge = await api.fetchChallenge(purpose: purpose);
    final solution = solveRankedPow(
      challenge: challenge.challenge,
      difficultyBits: challenge.difficultyBits,
    );
    final auth = await api.register(
      LeaderboardRegisterRequest(
        callsign: callsign,
        challenge: challenge.challenge,
        powNonce: solution.nonce,
        options: LeaderboardRegisterOptions(
          purpose: purpose,
          turnstileToken: turnstileToken,
        ),
      ),
    );
    return await _completeAuth(c, auth);
  } on RankedPowException catch (error) {
    _emitClientFailure(
      c,
      LeaderboardClientFailure.proofOfWorkFailed,
      detail: error.error.name,
    );
    return false;
  } on LeaderboardApiFailure catch (failure) {
    _emitApiFailure(c, failure);
    return false;
  }
}

/// Recovers an existing player with `playerId` and the current recovery code.
Future<bool> _recoverAccount(
  LeaderboardAccountController c, {
  required String playerId,
  required String recoveryCode,
}) async {
  final api = c.providerRef.read(leaderboardApiProvider);
  try {
    final auth = await api.recover(
      playerId: playerId,
      recoveryCode: recoveryCode,
    );
    return await _completeAuth(c, auth);
  } on LeaderboardApiFailure catch (failure) {
    _emitApiFailure(c, failure);
    return false;
  }
}

/// Records consent for the current [kConsentVersion] on the server.
Future<bool> _acceptConsent(LeaderboardAccountController c) async {
  final me = _requireSignedIn(c);
  if (me == null) {
    return false;
  }
  try {
    final consent = await c.providerRef
        .read(leaderboardApiProvider)
        .acceptConsent(kConsentVersion);
    _emit(c, _signedInState(c, me.withConsent(consent)));
    return true;
  } on LeaderboardApiFailure catch (failure) {
    _emitApiFailure(c, failure);
    return false;
  }
}

/// Clears the one-time recovery info once the user confirmed saving it.
void _consumeRecoveryInfo(LeaderboardAccountController c) {
  final current = c.accountState;
  _emit(
    c,
    LeaderboardAccountState(
      status: current.status,
      snapshot: current.snapshot,
      failure: current.failure,
    ),
  );
}

Future<bool> _loadProfile(
  LeaderboardAccountController c, {
  LeaderboardRecoveryInfo? recoveryInfo,
}) async {
  final api = c.providerRef.read(leaderboardApiProvider);
  final previous = c.accountState;
  final recovery = recoveryInfo ?? previous.recoveryInfo;
  try {
    final me = await api.getMe();
    final snapshot = LeaderboardAccountSnapshot(
      me: me,
      pendingDeletion: previous.pendingDeletion,
      purgeAfter: previous.purgeAfter,
    );
    _emit(
      c,
      LeaderboardAccountState(
        status: LeaderboardAccountStatus.signedIn,
        snapshot: snapshot,
        recoveryInfo: recovery,
      ),
    );
    return true;
  } on LeaderboardApiFailure catch (failure) {
    _emit(c, _profileFailureState(previous, failure, recovery));
    return false;
  }
}

LeaderboardAccountState _profileFailureState(
  LeaderboardAccountState previous,
  LeaderboardApiFailure failure,
  LeaderboardRecoveryInfo? recovery,
) {
  if (failure.isUnauthorized) {
    return LeaderboardAccountState(
      status: LeaderboardAccountStatus.signedOut,
      snapshot: const LeaderboardAccountSnapshot(),
      failure: _apiFailure(failure),
      recoveryInfo: recovery,
    );
  }
  return LeaderboardAccountState(
    status: LeaderboardAccountStatus.unavailable,
    snapshot: previous.snapshot,
    failure: _apiFailure(failure),
    recoveryInfo: recovery,
  );
}

Future<bool> _completeAuth(
  LeaderboardAccountController c,
  LeaderboardAuthResult auth,
) async {
  final recovery = LeaderboardRecoveryInfo(
    playerId: auth.playerId,
    publicId: auth.publicId,
    recoveryCode: auth.recoveryCode,
  );
  c.knownPlayerId = auth.playerId;
  final usesCookies =
      c.providerRef.read(leaderboardEndpointProvider)?.usesCookies ?? false;
  if (!usesCookies) {
    final saved = await _storeAuthCredentials(c, auth);
    if (!saved) {
      return false;
    }
  }
  return await _loadProfile(c, recoveryInfo: recovery);
}

Future<bool> _storeAuthCredentials(
  LeaderboardAccountController c,
  LeaderboardAuthResult auth,
) async {
  final recovery = LeaderboardRecoveryInfo(
    playerId: auth.playerId,
    publicId: auth.publicId,
    recoveryCode: auth.recoveryCode,
  );
  final token = auth.token;
  if (token == null) {
    _emit(
      c,
      LeaderboardAccountState(
        status: LeaderboardAccountStatus.unavailable,
        snapshot: const LeaderboardAccountSnapshot(),
        failure: _clientFailure(LeaderboardClientFailure.missingSessionToken),
        recoveryInfo: recovery,
      ),
    );
    return false;
  }
  final vault = c.providerRef.read(leaderboardCredentialVaultProvider);
  try {
    await vault.save(
      LeaderboardCredentials(
        playerId: auth.playerId,
        publicId: auth.publicId,
        token: token,
      ),
    );
  } on LeaderboardCredentialStoreUnavailable {
    _emitStoreUnavailable(
      c,
      LeaderboardClientFailure.credentialStorageUnavailable,
      recoveryInfo: recovery,
    );
    return false;
  }
  return true;
}

void _emitStoreUnavailable(
  LeaderboardAccountController c,
  LeaderboardClientFailure failure, {
  LeaderboardRecoveryInfo? recoveryInfo,
}) {
  _emit(
    c,
    LeaderboardAccountState(
      status: LeaderboardAccountStatus.unavailable,
      snapshot: const LeaderboardAccountSnapshot(),
      failure: _clientFailure(failure),
      recoveryInfo: recoveryInfo ?? c.accountState.recoveryInfo,
    ),
  );
}

LeaderboardMe? _requireSignedIn(LeaderboardAccountController c) {
  final state = c.accountState;
  final me = state.me;
  if (state.status != LeaderboardAccountStatus.signedIn || me == null) {
    _emitClientFailure(c, LeaderboardClientFailure.notSignedIn);
    return null;
  }
  if (state.pendingDeletion) {
    _emitClientFailure(c, LeaderboardClientFailure.pendingDeletionRestricted);
    return null;
  }
  return me;
}

/// Session actions exposed to the UI on [LeaderboardAccountController].
extension LeaderboardAccountSessionActions on LeaderboardAccountController {
  /// Loads stored credentials (desktop) or `/me` (Web cookie session).
  Future<void> refresh() => _refreshAccount(this);

  /// Challenge, PoW and registration; exposes one-time recovery info.
  Future<bool> register({
    required String callsign,
    String purpose = 'standard',
    String? turnstileToken,
  }) => _registerAccount(
    this,
    callsign: callsign,
    purpose: purpose,
    turnstileToken: turnstileToken,
  );

  /// Recovers an existing player with `playerId` and recovery code.
  Future<bool> recover({
    required String playerId,
    required String recoveryCode,
  }) => _recoverAccount(this, playerId: playerId, recoveryCode: recoveryCode);

  /// Records consent for the current [kConsentVersion] on the server.
  Future<bool> acceptConsent() => _acceptConsent(this);

  /// Clears one-time recovery info after the user saved it.
  void consumeRecoveryInfo() => _consumeRecoveryInfo(this);

  /// UI confirm-button alias for [consumeRecoveryInfo].
  void acknowledgeRecoveryInfo() => _consumeRecoveryInfo(this);
}
