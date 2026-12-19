part of 'history_backup.dart';

/// Reads the whole history and wraps it in a zip with a JSON manifest.
Future<HistoryBackupExport> createHistoryBackup(
  AppDatabase database, {
  required List<TrainingRunReview> sessionReviews,
  required String appVersion,
  required String buildNumber,
}) async {
  final qsos = await (database.select(
    database.qsoTable,
  )..orderBy([(row) => OrderingTerm.asc(row.id)])).get();
  final rawEvents = await (database.select(
    database.eventLogTable,
  )..orderBy([(row) => OrderingTerm.asc(row.id)])).get();
  final events = [
    for (final row in rawEvents)
      if (!isRankedJournalEventType(row.eventType)) row,
  ];

  final payload = <String, Object?>{
    'format': _format,
    'formatVersion': _formatVersion,
    'schemaVersion': appDatabaseSchemaVersion,
    'appVersion': appVersion,
    'buildNumber': buildNumber,
    'exportedAt': DateTime.now().toUtc().toIso8601String(),
    'counts': <String, int>{
      'qso': qsos.length,
      'eventLog': events.length,
      'sessionReview': sessionReviews.length,
    },
    'qso': [for (final row in qsos) _qsoToJson(row)],
    'eventLog': [for (final row in events) _eventToJson(row)],
    'sessionReviews': [for (final review in sessionReviews) review.encode()],
  };

  final archive = Archive()
    ..addFile(ArchiveFile.string(_historyEntryName, jsonEncode(payload)));

  return HistoryBackupExport(
    fileName: 'ssb-runner-history-${_timestamp()}.zip',
    bytes: ZipEncoder().encode(archive),
    qsoCount: qsos.length,
    eventCount: events.length,
  );
}

/// Parses and validates [bytes] without touching the database.
///
/// Every field is checked before anything is written, so a malformed file can
/// never leave a half-restored history behind.
HistoryBackup parseHistoryBackup(List<int> bytes) {
  if (bytes.isEmpty) {
    throw const HistoryBackupException('empty file');
  }
  final root = _decodeRoot(bytes);
  _validateFormat(root);
  final metadata = _readMetadata(root);
  final qsos = _readQsos(root);
  final events = _readEvents(root);
  final reviews = _readReviews(root);

  _validateUniqueIds(qsos.map((row) => row.id), 'qso');
  _validateUniqueIds(events.map((row) => row.id), 'eventLog');
  _validateCounts(root, qsos, events, reviews);

  return HistoryBackup(
    metadata: metadata,
    qsos: qsos,
    events: events,
    sessionReviews: reviews,
  );
}

Map<String, Object?> _decodeRoot(List<int> bytes) {
  final jsonBytes = _extractJsonBytes(bytes);
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(jsonBytes));
  } on Object {
    throw const HistoryBackupException('history.json is not valid JSON');
  }
  return _requireMap(decoded, 'root');
}

void _validateFormat(Map<String, Object?> root) {
  if (root['format'] != _format) {
    throw const HistoryBackupException('unknown backup format');
  }
  final formatVersion = _requireInt(root['formatVersion'], 'formatVersion');
  if (formatVersion > _formatVersion) {
    throw const HistoryBackupException(
      'backup format is newer than this build',
      createdByNewerVersion: true,
    );
  }
  if (formatVersion != _formatVersion) {
    throw const HistoryBackupException('unsupported backup format version');
  }
}

({
  int schemaVersion,
  String appVersion,
  String buildNumber,
  DateTime exportedAt,
})
_readMetadata(Map<String, Object?> root) {
  final schemaVersion = _requireInt(root['schemaVersion'], 'schemaVersion');
  if (schemaVersion > appDatabaseSchemaVersion) {
    throw const HistoryBackupException(
      'backup schema is newer than this build',
      createdByNewerVersion: true,
    );
  }
  if (schemaVersion < _minSupportedSchemaVersion) {
    throw const HistoryBackupException('backup schema is too old');
  }
  return (
    schemaVersion: schemaVersion,
    appVersion: _optionalString(root['appVersion']) ?? '',
    buildNumber: _optionalString(root['buildNumber']) ?? '',
    exportedAt: _requireDate(root['exportedAt'], 'exportedAt'),
  );
}

List<QsoTableData> _readQsos(Map<String, Object?> root) {
  final json = _requireList(root['qso'], 'qso');
  return [
    for (var index = 0; index < json.length; index++)
      _qsoFromJson(json[index], index),
  ];
}

List<EventLogTableData> _readEvents(Map<String, Object?> root) {
  final json = _requireList(root['eventLog'], 'eventLog');
  return [
    for (var index = 0; index < json.length; index++)
      _eventFromJson(json[index], index),
  ];
}

List<TrainingRunReview> _readReviews(Map<String, Object?> root) {
  final json = _requireList(root['sessionReviews'], 'sessionReviews');
  return [for (final item in json) _reviewFromJson(item)];
}

void _validateCounts(
  Map<String, Object?> root,
  List<QsoTableData> qsos,
  List<EventLogTableData> events,
  List<TrainingRunReview> reviews,
) {
  final counts = root['counts'];
  if (counts == null) {
    return;
  }
  final map = _requireMap(counts, 'counts');
  _validateCount(map['qso'], qsos.length, 'qso');
  _validateCount(map['eventLog'], events.length, 'eventLog');
  _validateCount(map['sessionReview'], reviews.length, 'sessionReview');
}
