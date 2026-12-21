/// Kinds produced by the strict JSON lexer.
enum ShareJsonKind { object, array, string, number, boolValue, nullValue }

/// One decoded JSON object member (duplicates are preserved in order).
class ShareJsonEntry {
  new(this.key, this.value);

  /// Decoded key text.
  final String key;

  /// Member value.
  final ShareJsonNode value;
}

/// A non-fatal issue located at a JSON pointer path during lexing.
class ShareJsonIssue {
  new(this.path, this.reason);

  /// Pointer path of the issue.
  final String path;

  /// `duplicate`, `malformed` or `limit`.
  final String reason;
}

/// Strictly parsed JSON node with raw number text retained.
class ShareJsonNode {
  const new _({
    required this.kind,
    this.entries = const <ShareJsonEntry>[],
    this.items = const <ShareJsonNode>[],
    this._scalar = const _JsonScalar(),
  });

  factory object(List<ShareJsonEntry> entries) {
    return ShareJsonNode._(kind: ShareJsonKind.object, entries: entries);
  }

  factory array(List<ShareJsonNode> items) {
    return ShareJsonNode._(kind: ShareJsonKind.array, items: items);
  }

  factory string(String value) {
    return ShareJsonNode._(
      kind: ShareJsonKind.string,
      scalar: _JsonScalar(stringValue: value),
    );
  }

  factory number(String raw, int? intValue) {
    return ShareJsonNode._(
      kind: ShareJsonKind.number,
      scalar: _JsonScalar(rawNumber: raw, intValue: intValue),
    );
  }

  factory boolean({required bool value}) {
    return ShareJsonNode._(
      kind: ShareJsonKind.boolValue,
      scalar: _JsonScalar(boolValue: value),
    );
  }

  factory nullValue() {
    return const ShareJsonNode._(kind: ShareJsonKind.nullValue);
  }

  /// Node kind.
  final ShareJsonKind kind;

  /// Object members when [kind] is `object`.
  final List<ShareJsonEntry> entries;

  /// Array items when [kind] is `array`.
  final List<ShareJsonNode> items;

  final _JsonScalar _scalar;

  /// Decoded string when [kind] is `string`.
  String? get stringValue => _scalar.stringValue;

  /// Original number lexeme when [kind] is `number`.
  String? get rawNumber => _scalar.rawNumber;

  /// Canonical safe integer value, or null for non-canonical numbers.
  int? get intValue => _scalar.intValue;

  /// Boolean value when [kind] is `boolValue`.
  bool? get boolValue => _scalar.boolValue;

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

class _JsonScalar {
  const new({this.stringValue, this.rawNumber, this.intValue, this.boolValue});

  final String? stringValue;
  final String? rawNumber;
  final int? intValue;
  final bool? boolValue;
}
