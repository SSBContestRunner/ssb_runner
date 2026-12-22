part of 'leaderboard_account_controller.dart';

/// Rotates the session token and stores the new bearer value on desktop.
Future<bool> _rotateTokenAccount(LeaderboardAccountController c) async {
  final me = _requireSignedIn(c);
  if (me == null) {
    return false;
  }
  try {
    final refresh = await c.providerRef
        .read(leaderboardApiProvider)
        .rotateToken();
    final stored = await _replaceDesktopToken(c, refresh.token);
    if (!stored) {
      return false;
    }
    _emit(c, _signedInState(c, me.withTokenExpiresAt(refresh.tokenExpiresAt)));
    return true;
  } on LeaderboardApiFailure catch (failure) {
    _emitApiFailure(c, failure);
    return false;
  }
}

/// Revokes the server session and clears locally stored credentials.
Future<bool> _revokeTokenAccount(LeaderboardAccountController c) async {
  LeaderboardApiFailure? authFailure;
  try {
    await c.providerRef.read(leaderboardApiProvider).revokeToken();
  } on LeaderboardApiFailure catch (failure) {
    if (!failure.isUnauthorized) {
      _emitApiFailure(c, failure);
      return false;
    }
    authFailure = failure;
  }
  final cleared = await _clearDesktopCredentials(c);
  if (!cleared) {
    return false;
  }
  c.knownPlayerId = null;
  _emit(c, _signedOutState(authFailure));
  return true;
}

/// Rotates the recovery code and returns the new one-time recovery info.
Future<bool> _rotateRecoveryCodeAccount(
  LeaderboardAccountController c,
  String recoveryCode,
) async {
  final me = _requireSignedIn(c);
  if (me == null) {
    return false;
  }
  try {
    final rotation = await c.providerRef
        .read(leaderboardApiProvider)
        .rotateRecoveryCode(recoveryCode);
    final stored = await _replaceDesktopToken(c, rotation.token);
    if (!stored) {
      return false;
    }
    final vault = c.providerRef.read(leaderboardCredentialVaultProvider);
    final recovery = LeaderboardRecoveryInfo(
      playerId: c.knownPlayerId ?? vault.playerId,
      publicId: me.publicId,
      recoveryCode: rotation.recoveryCode,
    );
    _emit(
      c,
      _signedInState(
        c,
        me.withTokenExpiresAt(rotation.tokenExpiresAt),
        recoveryInfo: recovery,
      ),
    );
    return true;
  } on LeaderboardApiFailure catch (failure) {
    _emitApiFailure(c, failure);
    return false;
  }
}

Future<bool> _replaceDesktopToken(
  LeaderboardAccountController c,
  String? newToken,
) async {
  final endpoint = c.providerRef.read(leaderboardEndpointProvider);
  if (endpoint?.usesCookies ?? false) {
    return true;
  }
  final vault = c.providerRef.read(leaderboardCredentialVaultProvider);
  final existing = vault.credentials;
  if (newToken == null || existing == null) {
    _emitClientFailure(c, LeaderboardClientFailure.missingSessionToken);
    return false;
  }
  try {
    await vault.save(
      LeaderboardCredentials(
        playerId: existing.playerId,
        publicId: existing.publicId,
        token: newToken,
      ),
    );
    return true;
  } on LeaderboardCredentialStoreUnavailable {
    _emitStoreUnavailable(
      c,
      LeaderboardClientFailure.credentialStorageUnavailable,
    );
    return false;
  }
}

Future<bool> _clearDesktopCredentials(LeaderboardAccountController c) async {
  final endpoint = c.providerRef.read(leaderboardEndpointProvider);
  if (endpoint?.usesCookies ?? false) {
    return true;
  }
  final vault = c.providerRef.read(leaderboardCredentialVaultProvider);
  try {
    await vault.clear();
    return true;
  } on LeaderboardCredentialStoreUnavailable {
    _emitStoreUnavailable(
      c,
      LeaderboardClientFailure.credentialStorageUnavailable,
    );
    return false;
  }
}

LeaderboardAccountState _signedOutState(LeaderboardApiFailure? failure) {
  return LeaderboardAccountState(
    status: LeaderboardAccountStatus.signedOut,
    snapshot: const LeaderboardAccountSnapshot(),
    failure: failure == null ? null : _apiFailure(failure),
  );
}

/// Credential rotation and logout actions of the account controller.
extension LeaderboardAccountSecurityActions on LeaderboardAccountController {
  /// Rotates the session token and stores the new bearer value on desktop.
  Future<bool> rotateToken() => _rotateTokenAccount(this);

  /// Revokes the server session and clears locally stored credentials.
  Future<bool> revokeToken() => _revokeTokenAccount(this);

  /// Rotates the recovery code and returns new one-time recovery info.
  Future<bool> rotateRecoveryCode(String recoveryCode) =>
      _rotateRecoveryCodeAccount(this, recoveryCode);
}
