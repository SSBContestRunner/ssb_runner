String? _pendingToken;

/// Stores a single-use verification token acquired on the crash report page
/// right before Catcher2 hands the report to the platform transport.
void setPendingCrashVerificationToken(String? token) {
  final trimmed = token?.trim();
  _pendingToken = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

/// Atomically reads and clears the pending verification token so a token can
/// never be replayed across submissions.
String? takePendingCrashVerificationToken() {
  final token = _pendingToken;
  _pendingToken = null;
  return token;
}

/// Clears any unused verification token (for example when the user dismisses
/// the crash report page).
void clearPendingCrashVerificationToken() {
  _pendingToken = null;
}
