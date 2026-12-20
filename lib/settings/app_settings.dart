import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/settings/app_settings_difficulty_types.dart';
import 'package:ssb_runner/settings/app_settings_ports.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';
import 'package:ssb_runner/update/update_channel.dart';

part 'app_settings_station.dart';
part 'app_settings_function_keys.dart';
part 'app_settings_replay.dart';
part 'app_settings_misc.dart';

class AppSettings {
  new({
    required SharedPreferencesWithCache prefs,
    ValueNotifier<AppLanguage>? languageNotifier,
    ValueNotifier<ThemeMode>? themeModeNotifier,
  }) : _prefs = prefs,
       languageNotifier =
           languageNotifier ??
           ValueNotifier(AppLanguage.fromId(prefs.getString(_settingLanguage))),
       themeModeNotifier =
           themeModeNotifier ??
           ValueNotifier(_themeModeFromId(prefs.getString(_settingThemeMode))) {
    this.languageNotifier.value = AppLanguage.fromId(
      prefs.getString(_settingLanguage),
    );
    this.themeModeNotifier.value = _themeModeFromId(
      prefs.getString(_settingThemeMode),
    );
  }

  final SharedPreferencesWithCache _prefs;

  /// Owned by `MainApp`, which listens to it to rebuild [MaterialApp.locale].
  /// AppSettings never disposes it.
  final ValueNotifier<AppLanguage> languageNotifier;

  /// Owned by `MainApp`, which listens to it to rebuild the theme mode.
  /// AppSettings never disposes it.
  final ValueNotifier<ThemeMode> themeModeNotifier;

  /// Bumped when the F1–F12 bindings change so the console and the keyboard
  /// reference refresh while they stay open.
  final ValueNotifier<int> functionKeysRevision = ValueNotifier(0);

  /// Bumped when a persisted setting that affects whether a run can start
  /// changes. Station exchange values are written straight to storage without a
  /// cubit, so the readiness views need their own signal to stay in sync.
  final ValueNotifier<int> settingsRevision = ValueNotifier(0);

  /// Installed by `ContestManager` so arming a replay can be refused while a
  /// session is already running. AppSettings does not own the manager.
  bool Function()? contestRunningCheck;

  /// Set once per instance when a stored F1–F12 table had to be repaired, so
  /// the warning is logged and the notice queued exactly once.
  bool _functionKeyRepairReported = false;

  /// Cached view of the single versioned difficulty record. It is refreshed
  /// when the stored text changes, so reading it on every rebuild is cheap.
  String? _difficultyRecordRaw;
  DifficultySelection? _difficultySelectionCache;
  DifficultyRecordIssue _difficultyIssueCache = DifficultyRecordIssue.none;
  bool _difficultySelectionLoaded = false;

  AppLanguage get language => languageNotifier.value;

  set language(AppLanguage value) {
    unawaited(_prefs.setString(_settingLanguage, value.id));
    languageNotifier.value = value;
  }

  ThemeMode get themeMode => themeModeNotifier.value;

  set themeMode(ThemeMode value) {
    unawaited(_prefs.setString(_settingThemeMode, value.name));
    themeModeNotifier.value = value;
  }

  /// Function key bindings are key-centric: every key F1–F12 always exists and
  /// may map to an [OperationAction] or to Spare (`action == null`).
  ///
  /// Stored values are normalized on read. A value that is not a known action
  /// id becomes Spare, and when one action appears on several keys the lowest
  /// F number keeps it while the later keys become Spare. A repair is
  /// persisted once and announced through [takeFunctionKeyRepairNotice].
  List<FunctionKeyBinding> get functionKeyBindings {
    final read = _readFunctionKeyBindings();
    if (!read.hasNewSettings) {
      return _finishFunctionKeyBindings(_migrateLegacyBindings());
    }
    final normalized = normalizeFunctionKeyBindings(read.candidates);
    final issues = [
      for (final key in read.invalidKeys)
        FunctionKeyIssue(type: FunctionKeyIssueType.invalidActionId, key: key),
      ...normalized.issues,
    ];
    if (issues.isEmpty) {
      return normalized.bindings;
    }
    _persistFunctionKeyBindings(normalized.bindings);
    _reportFunctionKeyRepair(issues);
    return normalized.bindings;
  }

  Future<bool> setFunctionKeyBindings(List<FunctionKeyBinding> bindings) async {
    final normalized = normalizeFunctionKeyBindings(bindings);
    final keys = bindings.map((binding) => binding.key).toSet();
    final complete =
        bindings.length == FunctionKey.values.length &&
        keys.length == FunctionKey.values.length &&
        FunctionKey.values.every(keys.contains);

    if (!normalized.isClean || !complete) {
      log.warn(
        'function key bindings rejected',
        tag: 'settings',
        fields: {
          'issueCount': normalized.issues.length,
          'bindingCount': bindings.length,
          'keyCount': keys.length,
        },
      );
      return false;
    }

    await Future.wait([
      for (final binding in normalized.bindings)
        _prefs.setString(
          '$_settingFunctionKeyPrefix${binding.key.label}',
          binding.action?.id ?? _spareValue,
        ),
    ]);
    functionKeysRevision.value++;
    return true;
  }

  /// The last normal-state *content* size, or null when it was never saved.
  ///
  /// One `"WxH"` string means a single write cannot leave a half-updated
  /// width/height pair behind.
  Size? get windowContentSize =>
      _parseWindowSize(_prefs.getString(_settingWindowContentSize));

  void saveWindowContentSize(Size size) {
    unawaited(
      _prefs.setString(
        _settingWindowContentSize,
        '${size.width.toStringAsFixed(1)}x${size.height.toStringAsFixed(1)}',
      ),
    );
  }
}

const _settingLanguage = 'setting_language';
const _settingThemeMode = 'setting_theme_mode';
const _settingContestId = 'setting_contest_id';
const _settingContestMode = 'setting_contest_mode';
const _settingStationCallsign = 'setting_station_callsign';
const _settingStationExchangePrefix = 'setting_station_exchange_';
const _settingContestDuration = 'setting_contest_duration';
const _settingFirstLaunchSetupDismissed =
    'setting_first_launch_setup_dismissed';
const _settingPhonicType = 'setting_phonic_type';
const _settingIncomingAccent = 'setting_incoming_accent';
const _settingVerboseLogging = 'setting_verbose_logging';
const _settingDifficulty = 'setting_difficulty';

/// Single versioned record holding the difficulty choice and custom slot.
/// The legacy [_settingDifficulty] key is read only when this one is absent.
const _settingDifficultyRecord = 'setting_difficulty_record_v1';
const _settingAudioVolume = 'setting_audio_volume';
const _settingAudioPreflightLowVolumeWarning =
    'setting_audio_preflight_low_volume_warning';
const _settingWindowContentSize = 'setting_window_content_size';
const _settingUpdateChannel = 'setting_update_channel';
const _settingUpdateAutoCheck = 'setting_update_auto_check';
const _settingUpdateSkippedTag = 'setting_update_skipped_tag';
const _settingUpdateCustomMirror = 'setting_update_custom_mirror';

/// Legacy, action-centric key bindings. Kept only for migration; never written.
const _settingKeyBindingPrefix = 'setting_key_binding_';
const _settingFunctionKeyPrefix = 'setting_function_key_';
const _settingFunctionKeyRepairNotice = 'setting_function_key_repair_notice';
const _spareValue = 'spare';
const _settingSessionHistory = 'setting_session_history';
const _settingListeningReviewMigration =
    'setting_listening_review_migration_v1';
const _settingReplayContent = 'setting_listening_review_replay_content';
const _settingQuestionSeed = 'setting_question_seed';
const _settingAudioSeed = 'setting_audio_seed';
const _settingPendingQuestionSeed = 'setting_pending_question_seed';
const _settingPendingAudioSeed = 'setting_pending_audio_seed';
const _settingPendingReplayRunId = 'setting_pending_replay_run_id';
const _settingPendingReplayV2 = 'setting_pending_replay_v2';
const _settingPendingChallenge = 'setting_pending_challenge_v1';
const _settingLockQuestionSeed = 'setting_lock_question_seed';
const _settingLockAudioSeed = 'setting_lock_audio_seed';

/// Light is the historical look, so an absent value keeps the previous theme.
ThemeMode _themeModeFromId(String? id) {
  for (final mode in ThemeMode.values) {
    if (mode.name == id) {
      return mode;
    }
  }
  return ThemeMode.light;
}

enum AppLanguage {
  auto('auto'),
  english('en'),
  simplifiedChinese('zh_Hans'),
  traditionalChinese('zh_Hant'),
  japanese('ja');

  new(this.id);

  final String id;

  static AppLanguage fromId(String? id) =>
      values.firstWhere((it) => it.id == id, orElse: () => auto);
}

enum OperationAction {
  cq('cq', 'CQ'),
  exchange('exchange', 'EXCH'),
  tu('tu', 'TU'),
  myCall('my-call', '<my>'),
  hisCall('his-call', '<his>'),
  before('before', 'B4'),
  again('again', 'AGN'),
  noCopy('no-copy', 'NIL'),
  wipe('wipe', 'Wipe');

  new(this.id, this.label);
  final String id;
  final String label;

  static OperationAction? fromId(String? id) {
    for (final action in values) {
      if (action.id == id) return action;
    }
    return null;
  }
}

/// The single source of the F1–F12 function keys. [defaultAction] is `null`
/// for Spare keys.
enum FunctionKey {
  f1('F1', LogicalKeyboardKey.f1, OperationAction.cq),
  f2('F2', LogicalKeyboardKey.f2, OperationAction.exchange),
  f3('F3', LogicalKeyboardKey.f3, OperationAction.tu),
  f4('F4', LogicalKeyboardKey.f4, OperationAction.myCall),
  f5('F5', LogicalKeyboardKey.f5, OperationAction.hisCall),
  f6('F6', LogicalKeyboardKey.f6, OperationAction.before),
  f7('F7', LogicalKeyboardKey.f7, OperationAction.again),
  f8('F8', LogicalKeyboardKey.f8, OperationAction.noCopy),
  f9('F9', LogicalKeyboardKey.f9, null),
  f10('F10', LogicalKeyboardKey.f10, null),
  f11('F11', LogicalKeyboardKey.f11, null),
  f12('F12', LogicalKeyboardKey.f12, OperationAction.wipe);

  new(this.label, this.logicalKey, this.defaultAction);

  final String label;
  final LogicalKeyboardKey logicalKey;
  final OperationAction? defaultAction;

  static FunctionKey? fromLabel(String label) {
    for (final key in values) {
      if (key.label == label) return key;
    }
    return null;
  }
}

class FunctionKeyBinding {
  const new(this.key, this.action);

  final FunctionKey key;
  final OperationAction? action;

  bool get isSpare => action == null;
}

/// Why one F-key could not keep its stored action.
enum FunctionKeyIssueType {
  /// The stored value is not a known [OperationAction] id.
  invalidActionId,

  /// The same action was claimed by an earlier key in the table.
  duplicateAction,
}

/// One normalization problem.
///
/// [key] is the key that loses its action and becomes Spare. For
/// [FunctionKeyIssueType.duplicateAction], [winner] is the lowest-numbered key
/// that keeps [action]. [action] is null for
/// [FunctionKeyIssueType.invalidActionId] because the id could not be resolved.
class FunctionKeyIssue {
  const new({required this.type, required this.key, this.action, this.winner});

  final FunctionKeyIssueType type;
  final FunctionKey key;
  final OperationAction? action;
  final FunctionKey? winner;
}

/// A complete, conflict-free table plus the problems that had to be repaired
/// to reach it.
class FunctionKeyNormalization {
  const new({required this.bindings, required this.issues});

  final List<FunctionKeyBinding> bindings;
  final List<FunctionKeyIssue> issues;

  bool get isClean => issues.isEmpty;
}

/// Enforces one action per table and one binding per key.
///
/// The result always follows [FunctionKey.values] order. When an action
/// appears on several keys the lowest F number keeps it and every later key
/// becomes Spare, which is the single rule shared by the loader and the
/// settings dialog.
FunctionKeyNormalization normalizeFunctionKeyBindings(
  List<FunctionKeyBinding> bindings,
) {
  final actionByKey = {
    for (final binding in bindings) binding.key: binding.action,
  };
  final normalized = <FunctionKeyBinding>[];
  final issues = <FunctionKeyIssue>[];
  final owner = <OperationAction, FunctionKey>{};

  for (final key in FunctionKey.values) {
    final action = actionByKey[key];
    if (action == null) {
      normalized.add(FunctionKeyBinding(key, null));
      continue;
    }

    final winner = owner[action];
    if (winner != null) {
      issues.add(
        FunctionKeyIssue(
          type: FunctionKeyIssueType.duplicateAction,
          key: key,
          action: action,
          winner: winner,
        ),
      );
      normalized.add(FunctionKeyBinding(key, null));
      continue;
    }

    owner[action] = key;
    normalized.add(FunctionKeyBinding(key, action));
  }

  return FunctionKeyNormalization(bindings: normalized, issues: issues);
}
