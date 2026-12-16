/// Failure categories surfaced by the update client.
enum UpdateFailure {
  offline,
  timeout,
  http,
  format,
  signature,
  integrity,
  conflict,
  disk,
  cancelled,
  unsupported,
  install,
}

/// Exception carrying a user-facing failure category.
class UpdateException implements Exception {
  const new(this.failure, [this.message = '']);

  final UpdateFailure failure;
  final String message;

  @override
  String toString() =>
      message.isEmpty ? 'UpdateException(${failure.name})' : message;
}
