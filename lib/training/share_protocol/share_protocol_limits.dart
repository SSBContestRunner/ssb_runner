/// Transport and protocol limits pinned by `registry.json` (`protocol.limits`).
abstract final class ShareProtocolLimits {
  /// Maximum ASCII characters in one share token.
  static const int tokenAsciiChars = 1024;

  /// Maximum decoded JSON size in UTF-8 bytes.
  static const int jsonUtf8Bytes = 2048;

  /// Maximum JSON container nesting depth (root object counts as one).
  static const int jsonContainerDepth = 12;

  /// Maximum element nesting depth (top-level element counts as one).
  static const int elementDepth = 4;

  /// Maximum number of elements in one message, including children.
  static const int totalElements = 32;

  /// Maximum UTF-8 bytes of one string value.
  static const int stringValueBytes = 128;

  /// Maximum UTF-8 bytes of one object key.
  static const int objectKeyBytes = 32;

  /// Maximum capabilities declared for one operation on one element.
  static const int reqPerElementPerOperation = 8;

  /// Maximum capabilities declared in one message.
  static const int reqTotal = 32;

  /// Maximum paste text inspected in bytes.
  static const int pasteTextBytes = 65536;

  /// Maximum token candidates inspected in pasted text.
  static const int pasteCandidates = 16;

  /// Maximum token characters that fit a save-link QR code.
  static const int saveQrTokenMax = 824;

  /// Maximum token characters that fit a poster QR code.
  static const int posterQrTokenMax = 831;

  /// Maximum token characters that fit a copied text link.
  static const int textLinkTokenMax = 1024;

  /// Fixed official share origin.
  static const String officialOrigin = 'https://s.ssbrunner.com';

  /// New share-link prefix (`https://s.ssbrunner.com/#s=`).
  static const String newShareUrlPrefix = '$officialOrigin/#s=';

  /// Suffix appended to new save links.
  static const String newSaveUrlSuffix = '&m=save';

  /// Byte overhead of a new share URL around the token.
  static const int newShareUrlOverheadBytes = 27;

  /// Byte overhead of a new save URL around the token.
  static const int newSaveUrlOverheadBytes = 34;

  /// Canonical display order of declared operations.
  static const List<String> operationKeys = <String>[
    'view',
    'forward',
    'savePoster',
    'd',
    's',
    'c',
  ];

  /// Order used to pick the primary operation result.
  static const List<String> operationPrimaryOrder = <String>[
    'data_error',
    'legacy_missing',
    'retired',
    'upgrade_required',
    'resource_unavailable',
    'carrier_limit',
  ];

  /// All reason codes that reject a whole candidate.
  static const Set<String> fatalReasons = <String>{
    'envelope',
    'limit',
    'marker',
  };

  /// Canonical result string for an operation that does not apply.
  static const String notApplicable = 'not_applicable';

  /// Canonical result string for a usable operation.
  static const String available = 'available';

  /// Canonical operation result when a newer reader is required.
  static const String upgradeRequired = 'upgrade_required';

  /// Canonical operation result for a legacy message with missing evidence.
  static const String legacyMissing = 'legacy_missing';

  /// Canonical operation result for a retired historical behavior.
  static const String retired = 'retired';

  /// Canonical operation result for invalid data.
  static const String dataError = 'data_error';

  /// Canonical operation result for a locally missing resource.
  static const String resourceUnavailable = 'resource_unavailable';

  /// Canonical operation result for a carrier that cannot hold the token.
  static const String carrierLimit = 'carrier_limit';

  /// Phase 1 projects applicable config operations to this state.
  static const String previewOnly = 'preview_only';
}
