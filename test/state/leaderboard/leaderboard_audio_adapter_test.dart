import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/contest_run/new/contest_rendered_voice.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_audio_adapter.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/training/training_session.dart';

const AudioTrainingProfile _profile = AudioTrainingProfile(
  difficulty: TrainingDifficulty.standard,
  seeds: TrainingSeeds(questionSeed: 1, audioSeed: 2),
  volume: 0.8,
);

class _FakePlayer extends AudioPlayer {
  bool started = false;
  int startCalls = 0;
  int stopCalls = 0;
  int clearCalls = 0;
  int profileCalls = 0;
  AudioTrainingProfile? lastProfile;
  final List<Uint8List> played = <Uint8List>[];

  @override
  bool get isStarted => started;

  @override
  void setTrainingProfile(AudioTrainingProfile? profile) {
    profileCalls++;
    lastProfile = profile;
  }

  @override
  Future<void> startPlay() async {
    started = true;
    startCalls++;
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

  @override
  void clearPreparedAudio([Object? key]) {
    clearCalls++;
  }

  @override
  void stopPlay() {
    started = false;
    stopCalls++;
  }
}

void main() {
  test('first question configures and starts the shared player once', () async {
    final player = _FakePlayer();
    final playedPcm = <Uint8List>[];
    final adapter = LeaderboardAudioAdapter(player, ({
      required callsign,
      required exchange,
    }) async {
      expect(callsign, 'JA1ABC');
      expect(exchange, '001');
      final pcm = Uint8List.fromList([1, 2, 3]);
      playedPcm.add(pcm);
      return RenderedVoice(pcm: pcm);
    }, _profile);

    await adapter.playQuestion(callsign: 'JA1ABC', exchange: '001');
    await adapter.playQuestion(callsign: 'JA1ABC', exchange: '001');

    expect(player.startCalls, 1);
    expect(player.profileCalls, 1);
    expect(player.lastProfile, _profile);
    expect(player.played, hasLength(2));
    expect(player.played.first, playedPcm.first);
  });

  test('empty or missing renders never start or queue audio', () async {
    final player = _FakePlayer();
    var call = 0;
    final adapter = LeaderboardAudioAdapter(player, ({
      required callsign,
      required exchange,
    }) async {
      call++;
      if (call == 1) return null;
      return RenderedVoice(pcm: Uint8List(0));
    }, _profile);

    await adapter.playQuestion(callsign: 'K1ABC', exchange: '1');
    await adapter.playQuestion(callsign: 'K1ABC', exchange: '1');

    expect(call, 2);
    expect(player.startCalls, 0);
    expect(player.profileCalls, 0);
    expect(player.played, isEmpty);
  });

  test(
    'stop clears prepared audio, stops playback and resets profile',
    () async {
      final player = _FakePlayer()..started = true;
      final adapter = LeaderboardAudioAdapter(
        player,
        ({required callsign, required exchange}) async =>
            RenderedVoice(pcm: Uint8List.fromList([9])),
        _profile,
      );

      await adapter.stop();

      expect(player.clearCalls, 1);
      expect(player.stopCalls, 1);
      expect(player.started, isFalse);
      expect(player.profileCalls, 1);
      expect(player.lastProfile, isNull);
    },
  );
}
