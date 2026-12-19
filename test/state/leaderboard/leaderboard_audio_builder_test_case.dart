import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/dxcc/prefix_row.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_audio_builder.dart';
import 'package:ssb_runner/training/training_profile.dart';

class _ToneLoader extends AudioLoader {
  @override
  Future<Uint8List> loadAudio(
    String accentDir,
    AudioPayload audioPayload,
  ) async => Uint8List.fromList(List<int>.filled(1600, 2));

  @override
  Future<List<Uint8List>> loadCallsignPieces(
    String accentDir,
    CallsignPayload callsignPayload,
  ) async => [Uint8List.fromList(List<int>.filled(1600, 2))];
}

class _FakePlayer extends AudioPlayer {
  final List<Uint8List> played = <Uint8List>[];
  bool started = false;

  @override
  bool get isStarted => started;

  @override
  void setTrainingProfile(AudioTrainingProfile? profile) {}

  @override
  Future<void> startPlay() async {
    started = true;
  }

  @override
  void stopPlay() {
    started = false;
  }

  @override
  void addAudioData(
    Uint8List pcmData, {
    bool isResetCurrentStream = false,
    AudioClipOptions clip = const AudioClipOptions(),
    int? loadMs,
  }) {
    played.add(pcmData);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('production audio port renders call plus exchange audio once', () async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final settings = AppSettings(prefs: prefs)
      ..contestId = 'CQ-WPX'
      ..stationCallsign = 'K1ABC';
    final dxcc = DxccManager(database: database)
      ..reload(const [
        PrefixRow(
          call: 'K',
          dxccId: 291,
          continent: 'NA',
          zones: (cqz: 5, ituz: 8),
        ),
      ]);
    final player = _FakePlayer();
    final port = createLeaderboardAudioPort(
      loader: _ToneLoader(),
      player: player,
      settings: settings,
      dxcc: dxcc,
    );

    await port.playQuestion(callsign: 'K1ABC', exchange: '001');

    expect(player.started, isTrue);
    expect(player.played, hasLength(1));
    expect(player.played.single, isNotEmpty);
    await port.stop();
    expect(player.started, isFalse);
  });
}
