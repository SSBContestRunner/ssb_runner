/// Server-side verdict fields of a settled ranked run.
class RankedVerdict {
  const new({
    required this.initialStatus,
    required this.status,
    this.reviewReason,
    this.rejectReason,
  });

  final String initialStatus;
  final String status;
  final String? reviewReason;
  final String? rejectReason;
}

/// Server-recomputed score fields of a settled ranked run.
class RankedScore {
  const new({
    required this.verifiedScore,
    required this.verifiedQsoCount,
    required this.normalizedScore,
  });

  final int verifiedScore;
  final int verifiedQsoCount;
  final double normalizedScore;
}

/// Identity of the frozen question pack a ranked run answered.
class RankedPackIdentity {
  const new({required this.packHash, required this.packLength});

  final String packHash;
  final int packLength;
}

/// Version snapshot of the ranked run, fixed by its ticket.
class RankedVersions {
  const new({
    required this.contentVersion,
    required this.generatorVersion,
    required this.rulesetVersion,
    required this.seedPoolVersion,
  });

  final String contentVersion;
  final int generatorVersion;
  final int rulesetVersion;
  final int seedPoolVersion;
}

/// The optional ranked summary attached to a `TrainingRunReview`.
///
/// Legacy reviews have no ranked summary and are shown as "unranked"; local
/// practice runs keep using the raw score fields.
class RankedRunSummary {
  const new({
    required this.verdict,
    required this.score,
    required this.pack,
    required this.versions,
  });

  factory fromJson(Map<String, Object?> json) => RankedRunSummary(
    verdict: RankedVerdict(
      initialStatus: _requiredText(json['initialStatus'], 'initialStatus'),
      status: _requiredText(json['status'], 'status'),
      reviewReason: _optionalText(json['reviewReason']),
      rejectReason: _optionalText(json['rejectReason']),
    ),
    score: RankedScore(
      verifiedScore: _requiredInt(json['verifiedScore'], 'verifiedScore'),
      verifiedQsoCount: _requiredInt(
        json['verifiedQsoCount'],
        'verifiedQsoCount',
      ),
      normalizedScore: _requiredDouble(
        json['normalizedScore'],
        'normalizedScore',
      ),
    ),
    pack: RankedPackIdentity(
      packHash: _requiredText(json['packHash'], 'packHash'),
      packLength: _requiredInt(json['packLength'], 'packLength'),
    ),
    versions: RankedVersions(
      contentVersion: _requiredText(json['contentVersion'], 'contentVersion'),
      generatorVersion: _requiredInt(
        json['generatorVersion'],
        'generatorVersion',
      ),
      rulesetVersion: _requiredInt(json['rulesetVersion'], 'rulesetVersion'),
      seedPoolVersion: _requiredInt(json['seedPoolVersion'], 'seedPoolVersion'),
    ),
  );

  final RankedVerdict verdict;
  final RankedScore score;
  final RankedPackIdentity pack;
  final RankedVersions versions;

  String get initialStatus => verdict.initialStatus;
  String get status => verdict.status;
  String? get reviewReason => verdict.reviewReason;
  String? get rejectReason => verdict.rejectReason;
  int get verifiedScore => score.verifiedScore;
  int get verifiedQsoCount => score.verifiedQsoCount;
  double get normalizedScore => score.normalizedScore;
  String get packHash => pack.packHash;
  int get packLength => pack.packLength;
  String get contentVersion => versions.contentVersion;
  int get generatorVersion => versions.generatorVersion;
  int get rulesetVersion => versions.rulesetVersion;
  int get seedPoolVersion => versions.seedPoolVersion;

  Map<String, Object> toJson() => {
    'initialStatus': initialStatus,
    'status': status,
    'reviewReason': ?reviewReason,
    'rejectReason': ?rejectReason,
    'verifiedScore': verifiedScore,
    'verifiedQsoCount': verifiedQsoCount,
    'normalizedScore': normalizedScore,
    'packHash': packHash,
    'packLength': packLength,
    'contentVersion': contentVersion,
    'generatorVersion': generatorVersion,
    'rulesetVersion': rulesetVersion,
    'seedPoolVersion': seedPoolVersion,
  };
}

String _requiredText(Object? value, String key) {
  if (value is String && value.isNotEmpty) return value;
  throw FormatException('ranked summary has no "$key"');
}

String? _optionalText(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

int _requiredInt(Object? value, String key) {
  if (value is int) return value;
  throw FormatException('ranked summary has no "$key"');
}

double _requiredDouble(Object? value, String key) {
  if (value is num) return value.toDouble();
  throw FormatException('ranked summary has no "$key"');
}
