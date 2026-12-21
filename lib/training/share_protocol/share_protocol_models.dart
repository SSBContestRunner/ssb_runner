/// One diagnosed issue at a JSON pointer path.
class ShareProtocolDiagnostic {
  ShareProtocolDiagnostic(this.path, this.reason, this.affectedOperations);

  /// Zero-based JSON pointer of the offending scope (`/` for the document).
  final String path;

  /// Stable reason code from the design (`missing`, `range`, ...).
  final String reason;

  /// Operations blocked or warned by this issue, in canonical order.
  final List<String> affectedOperations;

  /// Unknown element type, when `reason == unknown_type` or duplicate.
  String? type;

  /// Field key for missing/conflict/key diagnostics.
  String? field;

  /// Offending number or string value when safe to show.
  Object? value;

  /// Unknown object key for extension diagnostics.
  String? key;

  /// Required capability ID for `capability` diagnostics.
  String? capability;

  /// Missing element type for dependency diagnostics.
  String? element;

  /// Upper bound for dynamic range diagnostics.
  int? max;

  /// Whether this issue lowers the message summary to partially_supported.
  bool supportImpact = true;

  /// Whether this issue is per-element invalid data (not a conflict).
  bool invalidates = true;

  Map<String, Object?> toJson() => <String, Object?>{
    'path': path,
    'reason': reason,
    'affectedOperations': List<Object?>.from(affectedOperations),
    if (type != null) 'type': type,
    if (field != null) 'field': field,
    if (value != null) 'value': value,
    if (key != null) 'key': key,
    if (capability != null) 'capability': capability,
    if (element != null) 'element': element,
    if (max != null) 'max': max,
  };
}

/// One validated element in the ordered tree.
class ShareProtocolElement {
  ShareProtocolElement(this.typeId, this.path, this.data);

  /// Registered or unknown type ID.
  final String typeId;

  /// JSON pointer of this element (`/e/0`, `/e/2/e/0`, ...).
  final String path;

  /// Validated known fields; invalid and unknown values are omitted.
  Map<String, Object?> data;

  /// Child elements (effects under `d`).
  List<ShareProtocolElement> children = <ShareProtocolElement>[];

  /// Capability requirements declared per operation key.
  Map<String, List<String>> requirements = <String, List<String>>{};

  /// Whether the type is registered and locally supported.
  bool known = true;

  /// Element nesting depth (top-level is 1).
  int depth = 1;

  /// Diagnostics attached to this element (for per-element status).
  final List<ShareProtocolDiagnostic> diagnostics = <ShareProtocolDiagnostic>[];
}

/// Read-only view of a historical v1/v2 message.
class ShareLegacyMessage {
  /// Protocol version (`1` or `2`).
  int version = 0;

  /// `v1` or `v2` reader used.
  String format = '';

  /// Conclusion code: `legacy_missing`, `retired`, `malformed` or `conflict`.
  String conclusion = 'legacy_missing';

  /// Always true for a readable historical envelope.
  bool readable = true;

  /// Historical messages never execute as current challenges in phase 2.
  bool executable = false;

  /// Required new-protocol facts absent from the legacy payload.
  List<String> missing = <String>[];

  /// Safe display values derived from legacy fields.
  Map<String, Object?> display = <String, Object?>{};

  /// Original root JSON object for lossless forwarding and diagnostics.
  Map<String, Object?> raw = <String, Object?>{};
}

/// Result of parsing a new-format or legacy share input.
class ShareProtocolResult {
  /// `new`, `legacy` or `unreadable`.
  String format = 'unreadable';

  /// Where the token came from (`url`, `text`, `bare`, `query`, ...).
  String? inputKind;

  /// Original token text preserved verbatim for forwarding.
  String? token;

  /// Ordered top-level elements of a new-format message.
  List<ShareProtocolElement> elements = <ShareProtocolElement>[];

  /// Historical view when [format] is `legacy`.
  ShareLegacyMessage? legacy;

  /// All diagnostics in input order.
  List<ShareProtocolDiagnostic> diagnostics = <ShareProtocolDiagnostic>[];

  /// Per-operation result strings keyed by [ShareProtocolLimits.operationKeys].
  Map<String, String> operations = <String, String>{};

  /// Phase 1 UI projection (config operations preview only).
  Map<String, String> phase1 = <String, String>{};

  /// `supported`, `partially_supported`, `unsupported` or `invalid`.
  String summary = 'invalid';

  /// `verified`, `unverifiable`, `partially_invalid` or `invalid`.
  String validity = 'invalid';

  /// `full`, `partial` or `unknown`.
  String support = 'unknown';

  /// Whether the complete original token may be forwarded.
  bool canForward = false;

  /// Shared display summary values computed from validated fields.
  Map<String, Object?> display = <String, Object?>{};

  /// Carrier budget hints for the encoded token.
  Map<String, Object?>? carrier;

  /// Whether the result has a readable envelope.
  bool get readable => format != 'unreadable';

  /// Converts display-facing parse dimensions to a JSON map.
  Map<String, Object?> toParseJson() => <String, Object?>{
    'summary': summary,
    'validity': validity,
    'support': support,
  };
}

/// Carrier capacity projection for a token of [tokenChars] characters.
class ShareProtocolCarrierVerdict {
  ShareProtocolCarrierVerdict(this.carrier, this.limit, this.tokenChars);

  /// Carrier identifier: `saveQr`, `posterQr` or `textLink`.
  final String carrier;

  /// Maximum token characters for this carrier.
  final int limit;

  /// Measured token length.
  final int tokenChars;

  /// Whether the token fits without dropping content.
  bool get fits => tokenChars <= limit;

  /// Whether the full token can still be forwarded via another carrier.
  bool get forwardable => carrier != 'textLink' || fits;

  /// Diagnostic when the carrier overflows, or null when it fits.
  ShareProtocolDiagnostic? get diagnostic {
    if (fits) return null;
    if (carrier == 'textLink') {
      return ShareProtocolDiagnostic(
        '/',
        'limit',
        <String>['view', 'forward', 'savePoster', 'd', 's', 'c'],
      );
    }
    return ShareProtocolDiagnostic('/', 'carrier', <String>['forward']);
  }
}
