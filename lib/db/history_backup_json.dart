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
};

Map<String, Object?> _eventToJson(EventLogTableData row) => <String, Object?>{
  'id': row.id,
  'runId': row.runId,
  'elapsedMs': row.elapsedMs,
  'eventType': row.eventType,
  'payload': row.payload,
  'createdAtUtc': row.createdAtUtc,
};

QsoTableData _qsoFromJson(Object? value, int index) {
  try {
    final json = _requireMap(value, 'qso[$index]');
    return QsoTableData(
      id: _requirePositiveInt(json['id'], 'qso[$index].id'),
      utcInSeconds: _requireInt(
        json['utcInSeconds'],
        'qso[$index].utcInSeconds',
      ),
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
    );
  } on HistoryBackupException {
    rethrow;
  } on Object {
    throw HistoryBackupException('qso[$index] is malformed');
  }
}

EventLogTableData _eventFromJson(Object? value, int index) {
  try {
    final json = _requireMap(value, 'eventLog[$index]');
    return EventLogTableData(
      id: _requirePositiveInt(json['id'], 'eventLog[$index].id'),
      runId: _requireString(json['runId'], 'eventLog[$index].runId'),
      elapsedMs: _requireInt(json['elapsedMs'], 'eventLog[$index].elapsedMs'),
      eventType: _requireString(
        json['eventType'],
        'eventLog[$index].eventType',
      ),
      payload: _requireString(json['payload'], 'eventLog[$index].payload'),
      createdAtUtc: _requireInt(
        json['createdAtUtc'],
        'eventLog[$index].createdAtUtc',
      ),
    );
  } on HistoryBackupException {
    rethrow;
  } on Object {
    throw HistoryBackupException('eventLog[$index] is malformed');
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
  if (value is Map) {
    return value.map((key, item) => MapEntry<String, Object?>('$key', item));
  }
  throw HistoryBackupException('$path is not an object');
}

List<Object?> _requireList(Object? value, String path) {
  if (value is List) {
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

void _validateUniqueIds(Iterable<int> ids, String name) {
  final seen = <int>{};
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
