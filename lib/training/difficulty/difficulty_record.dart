import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/training/difficulty/difficulty_codec.dart';
import 'package:ssb_runner/training/difficulty/difficulty_presets.dart';
import 'package:ssb_runner/training/difficulty/difficulty_selection.dart';

/// Why a stored difficulty record could not be used as written.
enum DifficultyRecordIssue {
  /// The record was read and is valid.
  none,

  /// The stored text is not a valid record of the current schema.
  corrupt,

  /// The record was written by a newer build with a higher schema version.
  futureVersion,
}

/// Result of reading the persisted difficulty record.
class StoredDifficultySelection {
  const new({required this.selection, this.issue = DifficultyRecordIssue.none});

  final DifficultySelection selection;
  final DifficultyRecordIssue issue;
}

/// Decodes the persisted difficulty record, falling back to the default
/// official preset when it is missing, corrupt or from a future version.
///
/// The raw record itself is never rewritten here: a corrupt or newer record is
/// preserved on disk so a later build (or a manual export) can still read it,
/// and the operator is told which preset is used meanwhile.
StoredDifficultySelection readStoredDifficultySelection(
  String? raw, {
  String? legacyId,
}) {
  if (raw == null || raw.isEmpty) return _legacySelection(legacyId);
  return _readRecord(raw);
}

DifficultyPreset? _legacyPreset(String? legacyId) =>
    DifficultyPresetRegistry.presetForId(legacyId);

StoredDifficultySelection _legacySelection(String? legacyId) {
  final legacy = _legacyPreset(legacyId);
  return StoredDifficultySelection(
    selection: DifficultySelection.preset(
      legacy?.id ?? DifficultyPresetRegistry.defaultId,
    ),
  );
}

StoredDifficultySelection _readRecord(String raw) {
  final decoded = _decodeJson(raw);
  if (decoded is! Map<String, Object?>) {
    return _fallback(DifficultyRecordIssue.corrupt);
  }
  final version = decoded['v'];
  if (version is int && version > difficultySelectionSchemaVersion) {
    return _fallback(DifficultyRecordIssue.futureVersion);
  }
  final selection = decodeDifficultySelection(decoded);
  if (selection == null) return _fallback(DifficultyRecordIssue.corrupt);
  return StoredDifficultySelection(selection: selection);
}

Object? _decodeJson(String raw) {
  try {
    return jsonDecode(raw);
  } on FormatException {
    return null;
  }
}

StoredDifficultySelection _fallback(DifficultyRecordIssue issue) =>
    StoredDifficultySelection(
      selection: const DifficultySelection.preset(
        DifficultyPresetRegistry.defaultId,
      ),
      issue: issue,
    );

/// Reloads the shared-preferences cache after a rejected difficulty write.
///
/// `SharedPreferencesWithCache` updates its cache before awaiting the
/// platform, so a rejected write can leave the new record visible in memory.
/// This reloads the persisted state and returns the value now stored (or
/// [previousRaw] when the reload did not clear the rejected value). The caller
/// keeps its previously loaded selection authoritative.
Future<String?> recoverDifficultySelectionAfterFailedWrite({
  required SharedPreferencesWithCache prefs,
  required String key,
  required String? previousRaw,
}) async {
  try {
    await prefs.reloadCache();
  } on Object catch (error) {
    log.warn(
      'difficulty selection cache reload failed',
      tag: 'settings',
      fields: {'error': '$error'},
    );
  }
  return prefs.getString(key) ?? previousRaw;
}
