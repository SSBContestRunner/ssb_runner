import 'package:drift/drift.dart' show LazyDatabase, driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/callsign/callsign_loader.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/training/training_profile.dart';

import '../helpers/riverpod_test_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('station callsign edits are written through the settings', () async {
    final settings = await _settings();
    final container = createTestContainer(
      overrides: [
        appSettingsProvider.overrideWithValue(settings),
        contestManagerProvider.overrideWithValue(_stubManager(settings)),
      ],
    );

    container.read(settingsStateProvider.notifier).stationCallsign = 'K1ABC';

    expect(container.read(stationCallsignProvider), 'K1ABC');
    expect(settings.stationCallsign, 'K1ABC');
  });

  test('difficulty, phonic and accent writers persist the choice', () async {
    final settings = await _settings();
    final container = createTestContainer(
      overrides: [
        appSettingsProvider.overrideWithValue(settings),
        contestManagerProvider.overrideWithValue(_stubManager(settings)),
      ],
    );
    container.read(settingsStateProvider.notifier)
      ..setDifficulty(TrainingDifficulty.advanced)
      ..setPhonic(PhonicType.location)
      ..setIncomingAccent(IncomingAccent.uk)
      ..volume = 0.35;

    final snapshot = container.read(settingsStateProvider);
    expect(snapshot.difficultyId, TrainingDifficulty.advanced.id);
    expect(snapshot.phonicType, PhonicType.location);
    expect(snapshot.incomingAccent, IncomingAccent.uk);

    expect(settings.difficulty, TrainingDifficulty.advanced);
    expect(settings.phonicType, PhonicType.location);
    expect(settings.incomingAccent, IncomingAccent.uk);
    // The volume is persisted straight to storage; the audio engine reads it
    // from `AppSettings`, which is the source of truth for every consumer.
    expect(settings.audioVolume, 0.35);
  });

  test('null selections are ignored instead of clearing the setting', () async {
    final settings = await _settings();
    final container = createTestContainer(
      overrides: [
        appSettingsProvider.overrideWithValue(settings),
        contestManagerProvider.overrideWithValue(_stubManager(settings)),
      ],
    );
    final notifier = container.read(settingsStateProvider.notifier);
    final before = container.read(settingsStateProvider);

    notifier
      ..setMode(null)
      ..setDifficulty(null)
      ..setPhonic(null)
      ..setIncomingAccent(null);

    final after = container.read(settingsStateProvider);
    expect(after.contestModeId, before.contestModeId);
    expect(after.difficultyId, before.difficultyId);
    expect(after.phonicType, before.phonicType);
    expect(after.incomingAccent, before.incomingAccent);
    // Nothing was written at all, so no revision was bumped either.
    expect(after.revision, before.revision);
  });

  test('duration is clamped and reports whether it truncated', () async {
    final settings = await _settings();
    final container = createTestContainer(
      overrides: [
        appSettingsProvider.overrideWithValue(settings),
        contestManagerProvider.overrideWithValue(_stubManager(settings)),
      ],
    );
    final notifier = container.read(settingsStateProvider.notifier);

    final accepted = notifier.setDuration(30);
    expect(accepted, (value: 30, clamped: false));
    expect(settings.contestDuration, 30);

    final clamped = notifier.setDuration(999);
    expect(clamped, (value: 120, clamped: true));
    expect(settings.contestDuration, 120);
    expect(container.read(trainingOptionsProvider).duration, 120);
  });
}

/// An idle manager with a database that is never opened: the write tests only
/// need the projections, never a run.
ContestManager _stubManager(AppSettings settings) {
  final database = AppDatabase(
    LazyDatabase(
      () async =>
          throw StateError('The providers must not touch the database.'),
    ),
  );
  return ContestManager(
    contestDataManager: ContestDataManager(
      audio: ContestAudioPorts(
        audioLoader: AudioLoader(),
        audioPlayer: AudioPlayer(),
        appSettings: settings,
      ),
      storage: ContestStoragePorts(
        appDatabase: database,
        callsignLoader: CallsignLoader(),
        dxccManager: DxccManager(database: database),
      ),
      inputHandler: ContestInputHandler(),
    ),
  );
}

Future<AppSettings> _settings() async {
  final prefs = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
  return AppSettings(prefs: prefs);
}
