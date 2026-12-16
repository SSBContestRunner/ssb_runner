part of 'app_settings.dart';

extension AppSettingsUpdate on AppSettings {
  UpdateChannel get updateChannel =>
      parseUpdateChannel(_prefs.getString(_settingUpdateChannel));

  set updateChannel(UpdateChannel value) {
    unawaited(_prefs.setString(_settingUpdateChannel, value.id));
  }

  bool get updateAutoCheck => _prefs.getBool(_settingUpdateAutoCheck) ?? true;

  set updateAutoCheck(bool value) {
    unawaited(_prefs.setBool(_settingUpdateAutoCheck, value));
  }

  String? get updateSkippedTag => _prefs.getString(_settingUpdateSkippedTag);

  set updateSkippedTag(String? value) {
    if (value == null || value.isEmpty) {
      unawaited(_prefs.remove(_settingUpdateSkippedTag));
      return;
    }
    unawaited(_prefs.setString(_settingUpdateSkippedTag, value));
  }

  String? get updateCustomMirror =>
      _prefs.getString(_settingUpdateCustomMirror);

  set updateCustomMirror(String? value) {
    if (value == null || value.trim().isEmpty) {
      unawaited(_prefs.remove(_settingUpdateCustomMirror));
      return;
    }
    unawaited(_prefs.setString(_settingUpdateCustomMirror, value.trim()));
  }
}
