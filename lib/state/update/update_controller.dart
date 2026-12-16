import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/update/update_controller_deps.dart';

part 'update_controller_check.dart';
part 'update_controller_check_apply.dart';
part 'update_controller_download.dart';
part 'update_controller_download_finalize.dart';
part 'update_controller_install.dart';
part 'update_controller_install_support.dart';
part 'update_controller_restore.dart';
part 'update_controller_state.dart';

/// Application-level update state shared by the topbar and settings panel.
final updateControllerProvider =
    NotifierProvider<UpdateController, UpdateUiState>(UpdateController.new);

class UpdateController extends Notifier<UpdateUiState> {
  UpdatePlatformServices? _services;
  UpdateStateStore? _store;
  UpdateRuntimeState _runtime = const UpdateRuntimeState();
  AppSettings? _settings;
  InstalledRelease _installed = const InstalledRelease(
    version: null,
    buildNumber: null,
  );
  UpdatePrefs _prefs = const UpdatePrefs();
  List<UpdateCandidate> _candidates = const [];
  UpdateCancelToken? _downloadToken;
  _DownloadEpoch? _activeJob;
  int _downloadEpochCounter = 0;
  Future<void>? _checkInFlight;
  Timer? _timer;
  bool _started = false;
  bool _disposed = false;
  bool _installBusy = false;
  UpdateStartupOutcome _startupOutcome = UpdateStartupOutcome.none;

  @override
  UpdateUiState build() {
    ref.onDispose(_onDispose);
    return const UpdateUiState();
  }

  UpdateUiState get uiState => state;

  set uiState(UpdateUiState value) => state = value;

  Ref get providerRef => ref;

  /// Loads persisted state and restores cached offers after `AppBootReady`.
  Future<void> start() => _startUpdate(this);

  /// Checks for updates; concurrent calls share one in-flight request.
  Future<void> check({bool manual = false}) =>
      _checkUpdate(this, manual: manual);

  /// Changes the update channel and re-filters cached verified candidates.
  void setChannel(UpdateChannel channel) => _setUpdateChannel(this, channel);

  /// Enables or disables periodic background checks.
  void setAutoCheck({required bool value}) =>
      _setUpdateAutoCheck(this, value: value);

  /// Updates the optional mirror prefix and persists it.
  void setCustomMirror(String? raw) => _setUpdateMirror(this, raw);

  /// Hides the current offered version until a higher build appears.
  void skipCurrent() => _skipUpdateCurrent(this);

  /// Marks the startup install notice as shown.
  void consumeStartupOutcome() => _consumeUpdateStartup(this);

  /// Starts (or restarts) the single active download for the offered update.
  void startDownload() => _startUpdateDownload(this);

  /// Cancels the active transfer immediately and ignores late callbacks.
  void cancelDownload() => _cancelUpdateDownload(this);

  /// Opens the ready package's location (DMG/ZIP) without installing.
  Future<bool> reveal() => _revealUpdate(this);

  /// Installs the ready package after confirmation and requests app exit.
  Future<bool> install() => _installUpdate(this);

  /// Opens the release page for the offered version (or the releases list).
  Future<bool> openReleasePage() => _openUpdateReleasePage(this);

  void _onDispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _downloadToken?.cancel();
    _services?.transport.close();
  }
}
