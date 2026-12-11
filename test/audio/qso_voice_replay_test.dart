import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/audio/noise_bed.dart';
import 'package:ssb_runner/audio/noise_bed_prewarmer.dart';
import 'package:ssb_runner/audio/qso_voice_replay_service.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';
import 'package:ssb_runner/platform/audio/noise_bed_renderer_base.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/session_random.dart';
import 'package:ssb_runner/training/training_profile.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('replay composes callsign, 59 and serial in that order', () async {
    final loader = _FakeAudioLoader();
    final prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    final service = QsoVoiceReplayService(
      audioLoader: loader,
      audioPlayer: AudioPlayer(),
      appSettings: AppSettings(prefs: prefs),
    );

    final pcm = await service.compose(
      const QsoVoiceReplayRequest(
        callsign: 'JA1ABC',
        exchangeAudioText: '028',
        accentDir: 'JP',
        phonicType: PhonicType.standard,
        callPhonicDirs: ['ICAO', 'Number', 'ICAO', 'ICAO', 'ICAO', 'ICAO'],
        exchangePhonicDirs: ['Number', 'Number', 'Number'],
      ),
    );

    expect(loader.loadedTexts, ['JA1ABC', '028']);
    expect(pcm, [1, 2, 3]);
  });

  test('replay installs the same level model and volume', () async {
    final prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    final settings = AppSettings(prefs: prefs)
      ..difficulty = TrainingDifficulty.advanced
      ..audioVolume = 0.5;
    final player = _RecordingAudioPlayer();
    final service = QsoVoiceReplayService(
      audioLoader: _FakeAudioLoader(),
      audioPlayer: player,
      appSettings: settings,
    );

    service.prepare();

    final profile = player.installedProfile;
    expect(profile, isNotNull);
    expect(profile!.difficulty, TrainingDifficulty.advanced);
    expect(profile.volume, 0.5);
    expect(
      profile.bedVolume,
      closeTo(TrainingDifficulty.advanced.noiseBedGain * 0.5, 1e-9),
    );

    service.finish();
  });

  test('replay reuses the stand-by bed without claiming its seed', () async {
    final prefs = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(),
    );
    final settings = AppSettings(prefs: prefs)
      ..difficulty = TrainingDifficulty.standard;
    final prewarmer = NoiseBedPrewarmer(renderer: _FixedBedRenderer());
    await prewarmer.prepare(
      difficulty: TrainingDifficulty.standard,
      audioSeed: 4242,
    );

    final player = _RecordingAudioPlayer();
    final service = QsoVoiceReplayService(
      audioLoader: _FakeAudioLoader(),
      audioPlayer: player,
      appSettings: settings,
      bedPrewarmer: prewarmer,
    );

    service.prepare();

    expect(player.installedProfile?.audioSeed, 4242);
    // The same candidate is still available to the next training run.
    expect(prewarmer.claimAudioSeed(TrainingDifficulty.standard), 4242);
    service.finish();
  });

  test('resolved phonic dirs are cached and match the played letters', () {
    final loader = AudioLoader();

    final dirs = loader.resolvePhonicDirs('US', 'K1ABC', PhonicType.standard);
    expect(dirs, ['ICAO', 'Number', 'ICAO', 'ICAO', 'ICAO']);
    // The cache returns the same resolution instead of drawing new randoms.
    expect(
      loader.resolvePhonicDirs('US', 'K1ABC', PhonicType.standard),
      same(dirs),
    );

    expect(loader.resolvePhonicDirs('US', 'K1ABC', PhonicType.location), [
      'Location',
      'Number',
      'Location',
      'Location',
      'Location',
    ]);
  });

  test('replay callsign audio is rebuilt from the persisted dirs', () async {
    final loader = AudioLoader();

    final pcm = await loader.loadCallsignWithDirs('US', 'K1ABC', [
      'ICAO',
      'Number',
      'ICAO',
      'ICAO',
      'ICAO',
    ]);

    expect(pcm, isNotEmpty);
  });

  test('replay RST falls back to the US clip for an unknown accent', () async {
    final loader = AudioLoader();

    expect(await loader.loadReplayRstAudio('JP'), isNotEmpty);
    // XX has no Commons directory; the chain ends at US/Common/59.mp3.
    expect(await loader.loadReplayRstAudio('XX'), isNotEmpty);
  });

  test(
    'concurrent callsign loads keep the phonic sequence deterministic',
    () async {
      AudioLoader seeded() => AudioLoader()
        ..setSessionRandom(SessionRandom(99))
        ..beginRound();

      final first = seeded();
      final second = seeded();
      final payload = CallsignPayload(
        callsign: 'K1ABC',
        phonicType: PhonicType.mixed,
      );

      final firstPieces = await first.loadCallsignPieces('US', payload);
      final secondPieces = await second.loadCallsignPieces('US', payload);

      expect(firstPieces, hasLength(secondPieces.length));
      for (var index = 0; index < firstPieces.length; index++) {
        expect(firstPieces[index], orderedEquals(secondPieces[index]));
      }
      expect(
        first.resolvePhonicDirs('US', 'K1ABC', PhonicType.mixed),
        second.resolvePhonicDirs('US', 'K1ABC', PhonicType.mixed),
      );
    },
  );

  test('same-round replay reuses the locked phonic directories', () async {
    final loader = AudioLoader()
      ..setSessionRandom(SessionRandom(11))
      ..beginRound();
    final payload = CallsignPayload(
      callsign: 'K1ABC',
      phonicType: PhonicType.mixed,
    );

    final first = await loader.loadCallsignPieces('US', payload);
    final dirs = loader.resolvePhonicDirs('US', 'K1ABC', PhonicType.mixed);
    final second = await loader.loadCallsignPieces('US', payload);

    expect(second, hasLength(first.length));
    for (var index = 0; index < first.length; index++) {
      expect(second[index], orderedEquals(first[index]));
    }
    expect(
      loader.resolvePhonicDirs('US', 'K1ABC', PhonicType.mixed),
      same(dirs),
    );
  });
}

class _RecordingAudioPlayer extends AudioPlayer {
  AudioTrainingProfile? installedProfile;

  @override
  void setTrainingProfile(AudioTrainingProfile? profile) {
    installedProfile = profile;
    super.setTrainingProfile(profile);
  }
}

class _FixedBedRenderer implements NoiseBedRenderer {
  @override
  bool get rendersOffMainThread => true;

  @override
  Future<NoiseBedRenderResult> render(
    SsbSimConfig config,
    Duration duration, {
    bool Function()? isAudioActive,
  }) async {
    return NoiseBedRenderResult(
      pcm: Uint8List(4800),
      rms: noiseBedReferenceRms,
      offMainThread: false,
    );
  }
}

class _FakeAudioLoader extends AudioLoader {
  final List<String> loadedTexts = [];

  @override
  Future<Uint8List> loadCallsignWithDirs(
    String accentDir,
    String callsign,
    List<String> dirs,
  ) async {
    loadedTexts.add(callsign);
    return Uint8List.fromList([loadedTexts.length == 1 ? 1 : 3]);
  }

  @override
  Future<Uint8List> loadReplayRstAudio(String accentDir) async =>
      Uint8List.fromList([2]);
}
