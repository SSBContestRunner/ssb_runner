/// A ranked ticket face returned by `POST /tickets` or `/me.currentTicket`.
///
/// The model rejects unknown fields, missing fields and wrong types so a
/// malformed server response never silently becomes a runnable ticket.
class RankedTicket {
  new _(Map<String, Object?> json)
    : ticketId = _text(json, 'ticketId'),
      runId = _text(json, 'runId'),
      contestId = _text(json, 'contestId'),
      modeId = _text(json, 'modeId'),
      difficultyId = _text(json, 'difficultyId'),
      accentId = _text(json, 'accentId'),
      durationSeconds = _integer(json, 'durationSeconds'),
      stationCallsign = _text(json, 'stationCallsign'),
      stationContinent = _text(json, 'stationContinent'),
      questionSeed = _seed(json, 'questionSeed'),
      audioSeed = _seed(json, 'audioSeed'),
      variantNonce = _text(json, 'variantNonce'),
      packHash = _text(json, 'packHash'),
      packLength = _integer(json, 'packLength'),
      maxScore = _integer(json, 'maxScore'),
      manifestVersion = _integer(json, 'manifestVersion'),
      rulesetVersion = _integer(json, 'rulesetVersion'),
      generatorVersion = _integer(json, 'generatorVersion'),
      contentVersion = _text(json, 'contentVersion'),
      seedPoolVersion = _integer(json, 'seedPoolVersion'),
      startGraceSeconds = _integer(json, 'startGraceSeconds'),
      submitGraceSeconds = _integer(json, 'submitGraceSeconds'),
      issuedAt = _integer(json, 'issuedAt'),
      expiresAt = _integer(json, 'expiresAt'),
      status = _optionalText(json, 'status'),
      startedAt = _optionalInteger(json, 'startedAt');

  factory fromJson(Map<String, Object?> json) {
    final unknown = json.keys.where((key) => !_allowedKeys.contains(key));
    if (unknown.isNotEmpty) {
      throw FormatException('ticket has unknown field "${unknown.first}"');
    }
    return RankedTicket._(json);
  }

  final String ticketId;
  final String runId;
  final String contestId;
  final String modeId;
  final String difficultyId;
  final String accentId;
  final int durationSeconds;
  final String stationCallsign;
  final String stationContinent;
  final int questionSeed;
  final int audioSeed;
  final String variantNonce;
  final String packHash;
  final int packLength;
  final int maxScore;
  final int manifestVersion;
  final int rulesetVersion;
  final int generatorVersion;
  final String contentVersion;
  final int seedPoolVersion;
  final int startGraceSeconds;
  final int submitGraceSeconds;
  final int issuedAt;
  final int expiresAt;

  /// Read-only state from `/me.currentTicket`; null in the issue response.
  final String? status;

  /// Server start anchor when already started; null before `start`.
  final int? startedAt;

  bool get isStarted => startedAt != null;
  bool get isOpen => status == null || status == 'open';

  /// Canonical JSON form used by local journal snapshots and tests.
  Map<String, Object> toJson() => {
    'ticketId': ticketId,
    'runId': runId,
    'contestId': contestId,
    'modeId': modeId,
    'difficultyId': difficultyId,
    'accentId': accentId,
    'durationSeconds': durationSeconds,
    'stationCallsign': stationCallsign,
    'stationContinent': stationContinent,
    'questionSeed': questionSeed,
    'audioSeed': audioSeed,
    'variantNonce': variantNonce,
    'packHash': packHash,
    'packLength': packLength,
    'maxScore': maxScore,
    'manifestVersion': manifestVersion,
    'rulesetVersion': rulesetVersion,
    'generatorVersion': generatorVersion,
    'contentVersion': contentVersion,
    'seedPoolVersion': seedPoolVersion,
    'startGraceSeconds': startGraceSeconds,
    'submitGraceSeconds': submitGraceSeconds,
    'issuedAt': issuedAt,
    'expiresAt': expiresAt,
    'status': ?status,
    'startedAt': ?startedAt,
  };
}

const Set<String> _allowedKeys = <String>{
  'ticketId',
  'runId',
  'contestId',
  'modeId',
  'difficultyId',
  'accentId',
  'durationSeconds',
  'stationCallsign',
  'stationContinent',
  'questionSeed',
  'audioSeed',
  'variantNonce',
  'packHash',
  'packLength',
  'maxScore',
  'manifestVersion',
  'rulesetVersion',
  'generatorVersion',
  'contentVersion',
  'seedPoolVersion',
  'startGraceSeconds',
  'submitGraceSeconds',
  'issuedAt',
  'expiresAt',
  'status',
  'startedAt',
};

String _text(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is String && value.isNotEmpty) return value;
  throw FormatException('ticket.$key must be a non-empty string');
}

String? _optionalText(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is String && value.isNotEmpty) return value;
  throw FormatException('ticket.$key must be a non-empty string');
}

int _integer(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is int) return value;
  throw FormatException('ticket.$key must be an integer');
}

int? _optionalInteger(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is int) return value;
  throw FormatException('ticket.$key must be an integer');
}

int _seed(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is int) return value;
  if (value is String) {
    final parsed = int.tryParse(value);
    if (parsed != null) return parsed;
  }
  throw FormatException('ticket.$key must be a safe integer');
}
