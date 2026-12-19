part of 'history_backup.dart';

/// Reads the whole history and wraps it in a zip with a JSON manifest.
Future<HistoryBackupExport> createHistoryBackup(
  AppDatabase database, {
  required String appVersion,
  required String buildNumber,
  List<TrainingRunReview>? sessionReviews,
}) async {
  final tables = await _readTables(database);
  final qsos = tables.qsos;
  final events = tables.events;
  final mergedCatalog = _catalogWithLegacyReviews(
    tables.catalog,
    sessionReviews ?? const <TrainingRunReview>[],
    qsos,
    events,
  );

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
      'practiceRun': mergedCatalog.length,
      'sessionReview': mergedCatalog
          .where((row) => row.reviewJson != null)
          .length,
    },
    'qso': [for (final row in qsos) _qsoToJson(row)],
    'eventLog': [for (final row in events) _eventToJson(row)],
    'practiceRuns': [for (final row in mergedCatalog) _practiceRunToJson(row)],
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

Future<
  ({
    List<QsoTableData> qsos,
    List<EventLogTableData> events,
    List<PracticeRunTableData> catalog,
  })
>
_readTables(AppDatabase database) async {
  var qsos = <QsoTableData>[];
  var events = <EventLogTableData>[];
  var catalog = <PracticeRunTableData>[];
  await database.transaction(() async {
    qsos = await (database.select(
      database.qsoTable,
    )..orderBy([(row) => OrderingTerm.asc(row.id)])).get();
    final rawEvents = await (database.select(
      database.eventLogTable,
    )..orderBy([(row) => OrderingTerm.asc(row.id)])).get();
    events = [
      for (final row in rawEvents)
        if (!isRankedJournalEventType(row.eventType)) row,
    ];
    catalog = await (database.select(
      database.practiceRunTable,
    )..orderBy([(row) => OrderingTerm.asc(row.runId)])).get();
  });
  return (qsos: qsos, events: events, catalog: catalog);
}

List<PracticeRunTableData> _catalogWithLegacyReviews(
  List<PracticeRunTableData> catalog,
  List<TrainingRunReview> reviews,
  List<QsoTableData> qsos,
  List<EventLogTableData> events,
) {
  final have = {for (final row in catalog) row.runId};
  if (reviews.isEmpty) return catalog;
  final extra = <PracticeRunTableData>[];
  for (final entry in buildLegacyPracticeRuns(
    qsos: qsos,
    events: events,
    reviews: reviews,
  )) {
    if (have.contains(entry.summary.runId)) continue;
    final counts = entry.summary.counts;
    extra.add(
      PracticeRunTableData(
        runId: entry.summary.runId,
        startedAtUtc:
            entry.summary.schedule.startedAtUtc?.millisecondsSinceEpoch,
        startedAtEstimated: entry.summary.schedule.startedAtEstimated,
        endedAtUtc: entry.summary.schedule.endedAtUtc?.millisecondsSinceEpoch,
        contestId: entry.summary.setup.contest.contestId,
        contestName: entry.summary.setup.contest.contestName,
        modeId: entry.summary.setup.modeId,
        difficultyId: entry.summary.setup.difficultyId,
        reviewJson: entry.reviewJson,
        summarySource: entry.summary.setup.source.id,
        effectiveQsoCount: counts.effectiveQsoCount,
        correctQsoCount: counts.correctQsoCount,
        totalRecordCount: counts.totalRecordCount,
        errorRecordCount: counts.errorRecordCount,
        markedRecordCount: counts.markedRecordCount,
      ),
    );
  }
  return [...catalog, ...extra];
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
  final formatVersion = _validateFormat(root);
  final metadata = _readMetadata(root);
  final qsos = _readQsos(root);
  final events = _readEvents(root);
  final catalog = formatVersion == 1
      ? _catalogFromV1(root, qsos, events)
      : _readCatalog(root);
  _validateUniqueIds(qsos.map((row) => row.id), 'qso');
  _validateUniqueIds(events.map((row) => row.id), 'eventLog');
  _validateUniqueIds(catalog.map((row) => row.runId), 'practiceRun');
  _validateRelations(qsos, catalog);
  _validateCounts(root, formatVersion, (
    qsos: qsos,
    events: events,
    catalog: catalog,
  ));
  return HistoryBackup(
    metadata: metadata,
    qsos: qsos,
    events: events,
    catalog: catalog,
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

int _validateFormat(Map<String, Object?> root) {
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
  if (formatVersion != 1 && formatVersion != _formatVersion) {
    throw const HistoryBackupException('unsupported backup format version');
  }
  return formatVersion;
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

List<PracticeRunTableData> _readCatalog(Map<String, Object?> root) {
  final json = _requireList(root['practiceRuns'], 'practiceRuns');
  return [
    for (var index = 0; index < json.length; index++)
      _practiceRunFromJson(json[index], index),
  ];
}

List<PracticeRunTableData> _catalogFromV1(
  Map<String, Object?> root,
  List<QsoTableData> qsos,
  List<EventLogTableData> events,
) {
  final reviews = _readLegacyReviews(root);
  return [
    for (final entry in buildLegacyPracticeRuns(
      qsos: qsos,
      events: events,
      reviews: reviews,
    ))
      _dataFromEntry(entry),
  ];
}

List<TrainingRunReview> _readLegacyReviews(Map<String, Object?> root) {
  final raw = root['sessionReviews'];
  if (raw == null) return const [];
  final json = _requireList(raw, 'sessionReviews');
  return [for (final item in json) _reviewFromJson(item)];
}

PracticeRunTableData _dataFromEntry(PracticeRunEntry entry) {
  final summary = entry.summary;
  final counts = summary.counts;
  return PracticeRunTableData(
    runId: summary.runId,
    startedAtUtc: summary.schedule.startedAtUtc?.millisecondsSinceEpoch,
    startedAtEstimated: summary.schedule.startedAtEstimated,
    endedAtUtc: summary.schedule.endedAtUtc?.millisecondsSinceEpoch,
    contestId: summary.setup.contest.contestId,
    contestName: summary.setup.contest.contestName,
    modeId: summary.setup.modeId,
    difficultyId: summary.setup.difficultyId,
    reviewJson: entry.reviewJson,
    summarySource: summary.setup.source.id,
    effectiveQsoCount: counts.effectiveQsoCount,
    correctQsoCount: counts.correctQsoCount,
    totalRecordCount: counts.totalRecordCount,
    errorRecordCount: counts.errorRecordCount,
    markedRecordCount: counts.markedRecordCount,
  );
}

void _validateRelations(
  List<QsoTableData> qsos,
  List<PracticeRunTableData> catalog,
) {
  final runs = {for (final row in catalog) row.runId};
  for (final qso in qsos) {
    if (!runs.contains(qso.runId)) {
      throw HistoryBackupException(
        'qso ${qso.id} references unknown run ${qso.runId}',
      );
    }
  }
}

void _validateCounts(
  Map<String, Object?> root,
  int formatVersion,
  ({
    List<QsoTableData> qsos,
    List<EventLogTableData> events,
    List<PracticeRunTableData> catalog,
  })
  tables,
) {
  final counts = root['counts'];
  if (counts == null) return;
  final map = _requireMap(counts, 'counts');
  _validateCount(map['qso'], tables.qsos.length, 'qso');
  _validateCount(map['eventLog'], tables.events.length, 'eventLog');
  if (formatVersion == 1) {
    final reviews = _readLegacyReviews(root);
    _validateCount(map['sessionReview'], reviews.length, 'sessionReview');
    return;
  }
  _validateCount(map['practiceRun'], tables.catalog.length, 'practiceRun');
}
