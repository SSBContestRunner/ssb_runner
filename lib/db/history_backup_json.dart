part of 'history_backup.dart';

bool _isZipHeader(List<int> bytes) =>
    bytes.length >= 4 && _matchesPrefix(bytes, const [0x50, 0x4B, 0x03, 0x04]);

bool _matchesPrefix(List<int> bytes, List<int> prefix) {
  for (var index = 0; index < prefix.length; index++) {
    if (bytes[index] != prefix[index]) return false;
  }
  return true;
}

List<int> _extractJsonBytes(List<int> bytes) {
  if (!_isZipHeader(bytes)) {
    return bytes;
  }

  try {
    final archive = ZipDecoder().decodeBytes(bytes);
    for (final file in archive.files) {
      if (file.name == _historyEntryName && file.isFile) {
        return file.content;
      }
    }
  } on Object {
    throw const HistoryBackupException('zip archive is unreadable');
  }

  throw const HistoryBackupException('history.json is missing from the zip');
}

Map<String, Object?> _qsoToJson(QsoTableData row) => <String, Object?>{
  'id': row.id,
  'utcInSeconds': row.utcInSeconds,
  'runId': row.runId,
  'stationCallsign': row.stationCallsign,
  'callsign': row.callsign,
  'callsignCorrect': row.callsignCorrect,
  'exchange': row.exchange,
  'exchangeCorrect': row.exchangeCorrect,
  'accentDir': row.accentDir,
  'phonicType': row.phonicType,
  'callPhonicDirs': row.callPhonicDirs,
  'exchangePhonicDirs': row.exchangePhonicDirs,
  'isMarked': row.isMarked,
  'exchangeReadText': row.exchangeReadText,
};

Map<String, Object?> _eventToJson(EventLogTableData row) => <String, Object?>{
  'id': row.id,
  'runId': row.runId,
  'elapsedMs': row.elapsedMs,
  'eventType': row.eventType,
  'payload': row.payload,
  'createdAtUtc': row.createdAtUtc,
};

Map<String, Object?> _practiceRunToJson(PracticeRunTableData row) =>
    <String, Object?>{
      'runId': row.runId,
      'startedAtUtc': row.startedAtUtc,
      'startedAtEstimated': row.startedAtEstimated,
      'endedAtUtc': row.endedAtUtc,
      'contestId': row.contestId,
      'contestName': row.contestName,
      'modeId': row.modeId,
      'difficultyId': row.difficultyId,
      'reviewJson': row.reviewJson,
      'summarySource': row.summarySource,
      'effectiveQsoCount': row.effectiveQsoCount,
      'correctQsoCount': row.correctQsoCount,
      'totalRecordCount': row.totalRecordCount,
      'errorRecordCount': row.errorRecordCount,
      'markedRecordCount': row.markedRecordCount,
    };

QsoTableData _qsoFromJson(Object? value, int index) {
  final json = _requireMap(value, 'qso[$index]');
  return QsoTableData(
    id: _requirePositiveInt(json['id'], 'qso[$index].id'),
    utcInSeconds: _requireInt(json['utcInSeconds'], 'qso[$index].utcInSeconds'),
    runId: _requireString(json['runId'], 'qso[$index].runId'),
    stationCallsign: _requireString(
      json['stationCallsign'],
      'qso[$index].stationCallsign',
    ),
    callsign: _requireString(json['callsign'], 'qso[$index].callsign'),
    callsignCorrect: _requireString(
      json['callsignCorrect'],
      'qso[$index].callsignCorrect',
    ),
    exchange: _requireString(json['exchange'], 'qso[$index].exchange'),
    exchangeCorrect: _requireString(
      json['exchangeCorrect'],
      'qso[$index].exchangeCorrect',
    ),
    accentDir: _optionalString(json['accentDir']),
    phonicType: _optionalString(json['phonicType']),
    callPhonicDirs: _optionalString(json['callPhonicDirs']),
    exchangePhonicDirs: _optionalString(json['exchangePhonicDirs']),
    isMarked: _optionalBool(json['isMarked']) ?? false,
    exchangeReadText: _optionalString(json['exchangeReadText']),
  );
}

EventLogTableData _eventFromJson(Object? value, int index) {
  final json = _requireMap(value, 'eventLog[$index]');
  return EventLogTableData(
    id: _requirePositiveInt(json['id'], 'eventLog[$index].id'),
    runId: _requireString(json['runId'], 'eventLog[$index].runId'),
    elapsedMs: _requireInt(json['elapsedMs'], 'eventLog[$index].elapsedMs'),
    eventType: _requireString(json['eventType'], 'eventLog[$index].eventType'),
    payload: _requireString(json['payload'], 'eventLog[$index].payload'),
    createdAtUtc: _requireInt(
      json['createdAtUtc'],
      'eventLog[$index].createdAtUtc',
    ),
  );
}

PracticeRunTableData _practiceRunFromJson(Object? value, int index) {
  final json = _requireMap(value, 'practiceRuns[$index]');
  final path = 'practiceRuns[$index]';
  final reviewJson = _optionalString(json['reviewJson']);
  if (reviewJson != null) _validateReview(reviewJson, path);
  final source = _requireString(json['summarySource'], '$path.summarySource');
  if (PracticeRunSource.fromId(source).id != source) {
    throw HistoryBackupException('$path.summarySource is unknown');
  }
  return PracticeRunTableData(
    runId: _requireString(json['runId'], '$path.runId'),
    startedAtUtc: _optionalInt(json['startedAtUtc'], '$path.startedAtUtc'),
    startedAtEstimated: _optionalBool(json['startedAtEstimated']) ?? false,
    endedAtUtc: _optionalInt(json['endedAtUtc'], '$path.endedAtUtc'),
    contestId: _optionalString(json['contestId']),
    contestName: _optionalString(json['contestName']),
    modeId: _optionalString(json['modeId']),
    difficultyId: _optionalString(json['difficultyId']),
    reviewJson: reviewJson,
    summarySource: source,
    effectiveQsoCount: _nonNegativeInt(
      json['effectiveQsoCount'],
      '$path.effectiveQsoCount',
    ),
    correctQsoCount: _nonNegativeInt(
      json['correctQsoCount'],
      '$path.correctQsoCount',
    ),
    totalRecordCount: _nonNegativeInt(
      json['totalRecordCount'],
      '$path.totalRecordCount',
    ),
    errorRecordCount: _nonNegativeInt(
      json['errorRecordCount'],
      '$path.errorRecordCount',
    ),
    markedRecordCount: _nonNegativeInt(
      json['markedRecordCount'],
      '$path.markedRecordCount',
    ),
  );
}

void _validateReview(String reviewJson, String path) {
  try {
    TrainingRunReview.decode(reviewJson);
  } on Object {
    throw HistoryBackupException('$path.reviewJson is not a review');
  }
}

TrainingRunReview _reviewFromJson(Object? value) {
  final source = _requireString(value, 'sessionReviews[]');
  try {
    return TrainingRunReview.decode(source);
  } on Object {
    throw const HistoryBackupException('session review is malformed');
  }
}

Map<String, Object?> _requireMap(Object? value, String path) {
  if (value is Map<String, Object?>) {
    return value;
  }
  throw HistoryBackupException('$path is not an object');
}

List<Object?> _requireList(Object? value, String path) {
  if (value is List<Object?>) {
    return value;
  }
  throw HistoryBackupException('$path is not a list');
}

int _requireInt(Object? value, String path) {
  if (value is int) {
    return value;
  }
  if (value is num && value == value.truncate()) {
    return value.toInt();
  }
  throw HistoryBackupException('$path is not an integer');
}

int _requirePositiveInt(Object? value, String path) {
  final parsed = _requireInt(value, path);
  if (parsed <= 0) {
    throw HistoryBackupException('$path must be positive');
  }
  return parsed;
}

int _nonNegativeInt(Object? value, String path) {
  final parsed = _requireInt(value, path);
  if (parsed < 0) {
    throw HistoryBackupException('$path must not be negative');
  }
  return parsed;
}

int? _optionalInt(Object? value, String path) =>
    value == null ? null : _requireInt(value, path);

String _requireString(Object? value, String path) {
  if (value is String) {
    return value;
  }
  throw HistoryBackupException('$path is not a string');
}

String? _optionalString(Object? value) {
  if (value == null) {
    return null;
  }
  if (value is String) {
    return value;
  }
  throw const HistoryBackupException('optional string has the wrong type');
}

bool? _optionalBool(Object? value) {
  if (value == null) return null;
  if (value is bool) return value;
  throw const HistoryBackupException('optional boolean has the wrong type');
}

DateTime _requireDate(Object? value, String path) {
  final text = _requireString(value, path);
  final parsed = DateTime.tryParse(text);
  if (parsed == null) {
    throw HistoryBackupException('$path is not a timestamp');
  }
  return parsed.toUtc();
}

void _validateCount(Object? value, int actual, String name) {
  if (_requireInt(value, 'counts.$name') != actual) {
    throw HistoryBackupException('counts.$name does not match the rows');
  }
}

void _validateUniqueIds(Iterable<Object> ids, String name) {
  final seen = <Object>{};
  for (final id in ids) {
    if (!seen.add(id)) {
      throw HistoryBackupException('$name contains duplicate ids');
    }
  }
}

String _timestamp() {
  final now = DateTime.now();
  String two(int value) => value.toString().padLeft(2, '0');

  return '${now.year}${two(now.month)}${two(now.day)}'
      '-${two(now.hour)}${two(now.minute)}${two(now.second)}';
}
