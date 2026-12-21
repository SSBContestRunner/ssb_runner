/// Fatal envelope failure raised by the strict JSON lexer.
class ShareJsonFatal implements Exception {
  new(this.reason, this.path);

  /// `envelope` or `limit`.
  final String reason;

  /// Pointer path of the failure.
  final String path;
}
