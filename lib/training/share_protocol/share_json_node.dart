/// Kinds produced by the strict JSON lexer.
enum ShareJsonKind { object, array, string, number, boolValue, nullValue }

/// One decoded JSON object member (duplicates are preserved in order).
class ShareJsonEntry {
  ShareJsonEntry(this.key, this.value);

  /// Decoded key text.
  final String key;

  /// Member value.
  final ShareJsonNode value;
}

/// A non-fatal issue located at a JSON pointer path during lexing.
class ShareJsonIssue {
  ShareJsonIssue(this.path, this.reason);

  /// Pointer path of the issue.
  final String path;

  /// `duplicate`, `malformed` or `limit`.
  final String reason;
}

/// Strictly parsed JSON node with raw number text retained.
class ShareJsonNode {
  const ShareJsonNode._({
    required this.kind,
    this.entries = const <ShareJsonEntry>[],
    this.items = const <ShareJsonNode>[],
    this.stringValue,
    this.rawNumber,
    this.intValue,
    this.boolValue,
  });

  factory ShareJsonNode.object(List<ShareJsonEntry> entries) {
    return ShareJsonNode._(kind: ShareJsonKind.object, entries: entries);
  }

  factory ShareJsonNode.array(List<ShareJsonNode> items) {
    return ShareJsonNode._(kind: ShareJsonKind.array, items: items);
  }

  factory ShareJsonNode.string(String value) {
    return ShareJsonNode._(kind: ShareJsonKind.string, stringValue: value);
  }

  factory ShareJsonNode.number(String raw, int? intValue) {
    return ShareJsonNode._(
      kind: ShareJsonKind.number,
      rawNumber: raw,
      intValue: intValue,
    );
  }

  factory ShareJsonNode.boolValue(bool value) {
    return ShareJsonNode._(kind: ShareJsonKind.boolValue, boolValue: value);
  }

  factory ShareJsonNode.nullValue() {
    return const ShareJsonNode._(kind: ShareJsonKind.nullValue);
  }

  /// Node kind.
  final ShareJsonKind kind;

  /// Object members when [kind] is `object`.
  final List<ShareJsonEntry> entries;

  /// Array items when [kind] is `array`.
  final List<ShareJsonNode> items;

  /// Decoded string when [kind] is `string`.
  final String? stringValue;

  /// Original number lexeme when [kind] is `number`.
  final String? rawNumber;

  /// Canonical safe integer value, or null for non-canonical numbers.
  final int? intValue;

  /// Boolean value when [kind] is `boolValue`.
  final bool? boolValue;

  /// Returns the last member with [key], or null.
  ShareJsonNode? field(String key) {
    ShareJsonNode? found;
    for (final entry in entries) {
      if (entry.key == key) found = entry.value;
    }
    return found;
  }

  /// Returns all member keys in source order.
  Iterable<String> get keys => entries.map((entry) => entry.key);
}
