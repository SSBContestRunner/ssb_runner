/// A user-facing preflight failure with an actionable message.
class PreflightException implements Exception {
  const new(this.message);

  final String message;

  @override
  String toString() => message;
}
