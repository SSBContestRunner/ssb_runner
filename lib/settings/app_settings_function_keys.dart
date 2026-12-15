part of 'app_settings.dart';

extension AppSettingsFunctionKeys on AppSettings {
  ({
    List<FunctionKeyBinding> candidates,
    List<FunctionKey> invalidKeys,
    bool hasNewSettings,
  })
  _readFunctionKeyBindings() {
    final candidates = <FunctionKeyBinding>[];
    final invalidKeys = <FunctionKey>[];
    var hasNewSettings = false;
    for (final key in FunctionKey.values) {
      final raw = _prefs.getString('$_settingFunctionKeyPrefix${key.label}');
      if (raw != null) hasNewSettings = true;
      candidates.add(_bindingFor(key, raw, invalidKeys));
    }
    return (
      candidates: candidates,
      invalidKeys: invalidKeys,
      hasNewSettings: hasNewSettings,
    );
  }

  FunctionKeyBinding _bindingFor(
    FunctionKey key,
    String? raw,
    List<FunctionKey> invalidKeys,
  ) {
    if (raw == null) return FunctionKeyBinding(key, key.defaultAction);
    if (raw == _spareValue) return FunctionKeyBinding(key, null);
    final action = OperationAction.fromId(raw);
    if (action == null) invalidKeys.add(key);
    return FunctionKeyBinding(key, action);
  }

  List<FunctionKeyBinding> _finishFunctionKeyBindings(
    List<FunctionKeyBinding> bindings,
  ) {
    final normalized = normalizeFunctionKeyBindings(bindings);
    _persistFunctionKeyBindings(normalized.bindings);
    _reportFunctionKeyRepair(normalized.issues);
    return normalized.bindings;
  }

  /// Persists the complete F1–F12 table.
  ///
  /// Returns `false` and writes nothing when the table is incomplete or binds
  /// one action to more than one key, so a caller can never turn a valid
  /// configuration into a conflicting one.
  void _persistFunctionKeyBindings(List<FunctionKeyBinding> bindings) {
    for (final binding in bindings) {
      unawaited(
        _prefs.setString(
          '$_settingFunctionKeyPrefix${binding.key.label}',
          binding.action?.id ?? _spareValue,
        ),
      );
    }
  }

  /// True while an automatically repaired F1–F12 table has not been shown yet.
  bool get functionKeyRepairNoticePending =>
      _prefs.getBool(_settingFunctionKeyRepairNotice) ?? false;

  /// Consumes the one-shot repair notice so it is shown at most once, even
  /// across restarts.
  bool takeFunctionKeyRepairNotice() {
    if (!functionKeyRepairNoticePending) return false;
    unawaited(_prefs.remove(_settingFunctionKeyRepairNotice));
    return true;
  }

  /// Logs a one-off repair and leaves a persisted flag so the UI can tell the
  /// operator once. Repeated reads in one session must not re-report.
  void _reportFunctionKeyRepair(List<FunctionKeyIssue> issues) {
    if (issues.isEmpty || _functionKeyRepairReported) return;
    _functionKeyRepairReported = true;
    log.warn(
      'function key bindings repaired',
      tag: 'settings',
      fields: {
        'duplicateActions': [
          for (final issue in issues)
            if (issue.type == FunctionKeyIssueType.duplicateAction)
              '${issue.action!.label}:${issue.winner!.label}->${issue.key.label}',
        ],
        'invalidActionKeys': [
          for (final issue in issues)
            if (issue.type == FunctionKeyIssueType.invalidActionId)
              issue.key.label,
        ],
      },
    );
    unawaited(_prefs.setBool(_settingFunctionKeyRepairNotice, true));
  }

  /// One-time migration from the old action-centric settings. The new default
  /// table is the base; each action the operator had customised moves to its
  /// stored key. A displaced action becomes Spare (user customisation wins).
  List<FunctionKeyBinding> _migrateLegacyBindings() {
    final defaults = [
      for (final key in FunctionKey.values)
        FunctionKeyBinding(key, key.defaultAction),
    ];
    final legacy = _legacyBindings();
    if (legacy.isEmpty) return defaults;
    for (final entry in legacy.entries) {
      _applyLegacyBinding(defaults, entry);
    }
    return defaults;
  }

  Map<OperationAction, FunctionKey> _legacyBindings() {
    final legacy = <OperationAction, FunctionKey>{};
    for (final action in OperationAction.values) {
      final label = _prefs.getString('$_settingKeyBindingPrefix${action.id}');
      if (label == null) continue;
      final key = FunctionKey.fromLabel(label);
      if (key != null) legacy[action] = key;
    }
    return legacy;
  }

  void _applyLegacyBinding(
    List<FunctionKeyBinding> defaults,
    MapEntry<OperationAction, FunctionKey> entry,
  ) {
    for (var index = 0; index < defaults.length; index++) {
      if (defaults[index].action == entry.key) {
        defaults[index] = FunctionKeyBinding(defaults[index].key, null);
      }
    }

    final targetIndex = defaults.indexWhere(
      (binding) => binding.key == entry.value,
    );
    final displaced = defaults[targetIndex].action;
    defaults[targetIndex] = FunctionKeyBinding(entry.value, entry.key);

    if (displaced != null && displaced != entry.key) {
      log.warn(
        'function key binding conflict during migration',
        tag: 'settings',
        fields: {
          'key': entry.value.label,
          'action': entry.key.id,
          'displaced': displaced.id,
        },
      );
    }
  }
}
