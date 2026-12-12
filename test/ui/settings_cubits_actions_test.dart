import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/ui/main_page/settings_cubits.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('station callsign edits are written through the settings', () async {
    final settings = await _settings();
    final cubit = StationCallsignCubit(appSettings: settings);
    addTearDown(cubit.close);

    cubit.onCallSignChange('K1ABC');

    expect(cubit.state, 'K1ABC');
    expect(settings.stationCallsign, 'K1ABC');
  });

  test('difficulty, phonic and accent writers persist the choice', () async {
    final settings = await _settings();
    final cubit = TrainingOptionsCubit(settings);
    addTearDown(cubit.close);

    cubit
      ..setDifficulty(TrainingDifficulty.advanced)
      ..setPhonic(PhonicType.location)
      ..setIncomingAccent(IncomingAccent.uk)
      ..setVolume(0.35);

    expect(cubit.state.difficulty, TrainingDifficulty.advanced);
    expect(cubit.state.phonicType, PhonicType.location);
    expect(cubit.state.incomingAccent, IncomingAccent.uk);
    expect(cubit.state.volume, 0.35);

    expect(settings.difficulty, TrainingDifficulty.advanced);
    expect(settings.phonicType, PhonicType.location);
    expect(settings.incomingAccent, IncomingAccent.uk);
    expect(settings.audioVolume, 0.35);
  });

  testWidgets('a cleared duration box falls back to the stored value on blur', (
    tester,
  ) async {
    final settings = await _settings()
      ..contestDuration = 25;
    final cubit = TrainingOptionsCubit(settings);
    addTearDown(cubit.close);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              TextField(
                key: const Key('duration-field'),
                focusNode: cubit.durationFocusNode,
                controller: cubit.durationController,
              ),
              const TextField(key: Key('other-field')),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('duration-field')));
    await tester.pump();
    expect(cubit.durationFocusNode.hasFocus, isTrue);

    await tester.enterText(find.byKey(const Key('duration-field')), '');
    await tester.pump();
    expect(cubit.durationController.text, isEmpty);

    await tester.tap(find.byKey(const Key('other-field')));
    await tester.pump();

    expect(cubit.durationFocusNode.hasFocus, isFalse);
    expect(
      cubit.durationController.text,
      '25',
      reason: 'the field must never show a blank duration after blur',
    );
    expect(cubit.state.duration, 25);
    expect(tester.takeException(), isNull);
  });

  test('null selections are ignored instead of clearing the setting', () async {
    final settings = await _settings();
    final cubit = TrainingOptionsCubit(settings);
    addTearDown(cubit.close);

    final before = cubit.state;
    cubit
      ..setMode(null)
      ..setDifficulty(null)
      ..setPhonic(null)
      ..setIncomingAccent(null);

    expect(cubit.state.sameAs(before), isTrue);
  });
}

Future<AppSettings> _settings() async {
  final prefs = await SharedPreferencesWithCache.create(
    cacheOptions: const SharedPreferencesWithCacheOptions(),
  );
  return AppSettings(prefs: prefs);
}
