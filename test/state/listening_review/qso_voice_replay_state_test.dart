import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/pcm_waveform.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_state.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';

import '../../helpers/qso_result_fixture.dart';

void main() {
  test('the replay key is a value object', () {
    const key = QsoVoiceReplayKey(
      runId: 'run-1',
      qsoId: 1,
      content: ReplayContent.callOnly,
      call: 'K1ABC',
    );

    expect(
      key,
      const QsoVoiceReplayKey(
        runId: 'run-1',
        qsoId: 1,
        content: ReplayContent.callOnly,
        call: 'K1ABC',
      ),
    );
    expect(
      key.hashCode,
      const QsoVoiceReplayKey(
        runId: 'run-1',
        qsoId: 1,
        content: ReplayContent.callOnly,
        call: 'K1ABC',
      ).hashCode,
    );
    expect(
      key,
      isNot(
        const QsoVoiceReplayKey(
          runId: 'run-1',
          qsoId: 2,
          content: ReplayContent.callOnly,
          call: 'K1ABC',
        ),
      ),
    );
  });

  test('the clip info exposes the waveform duration', () {
    final waveform = PcmWaveform.fromPcm(Uint8List(16));
    final clip = QsoVoiceReplayClipInfo(waveform: waveform);

    expect(clip.duration, waveform.duration);
  });

  test('playback copyWith replaces and clears the failure', () {
    final waveform = PcmWaveform.fromPcm(Uint8List(16));
    const base = QsoVoicePlayback(
      position: Duration(seconds: 1),
      blind: true,
      failure: QsoVoiceReplayFailure.emptyAudio,
    );

    final withClip = base.copyWith(
      clip: QsoVoiceReplayClipInfo(waveform: waveform),
      position: const Duration(seconds: 2),
      blind: false,
    );
    expect(withClip.clip?.waveform, same(waveform));
    expect(withClip.position, const Duration(seconds: 2));
    expect(withClip.blind, isFalse);
    expect(withClip.failure, QsoVoiceReplayFailure.emptyAudio);

    final replaced = base.copyWith(failure: QsoVoiceReplayFailure.rowMissing);
    expect(replaced.failure, QsoVoiceReplayFailure.rowMissing);

    final cleared = base.copyWith(failure: null);
    expect(cleared.failure, isNull);

    expect(base.copyWith().failure, QsoVoiceReplayFailure.emptyAudio);
    expect(base.copyWith().position, const Duration(seconds: 1));
  });

  test('the state projects the current playback', () {
    final waveform = PcmWaveform.fromPcm(Uint8List(16));
    final state = QsoVoiceReplayState(
      key: const QsoVoiceReplayKey(
        runId: 'run-1',
        qsoId: 3,
        content: ReplayContent.both,
      ),
      notice: const QsoVoiceReplayNotice(
        seq: 1,
        kind: QsoVoiceReplayNoticeKind.stopped,
        calls: QsoVoiceReplayCalls(fromCall: 'K1ABC', toCall: 'K2DEF'),
      ),
      playback: QsoVoicePlayback(
        clip: QsoVoiceReplayClipInfo(waveform: waveform),
        position: const Duration(milliseconds: 200),
        blind: true,
        failure: QsoVoiceReplayFailure.audioUnavailable,
      ),
    );

    expect(state.playingId, 3);
    expect(state.isShowingPlayer, isTrue);
    expect(state.waveform, same(waveform));
    expect(state.position, const Duration(milliseconds: 200));
    expect(state.duration, waveform.duration);
    expect(state.failure, QsoVoiceReplayFailure.audioUnavailable);
    expect(state.notice?.fromCall, 'K1ABC');
    expect(state.notice?.toCall, 'K2DEF');
  });

  test('an empty state projects nothing', () {
    const state = QsoVoiceReplayState();

    expect(state.playingId, isNull);
    expect(state.isShowingPlayer, isFalse);
    expect(state.waveform, isNull);
    expect(state.position, Duration.zero);
    expect(state.duration, Duration.zero);
    expect(state.failure, isNull);
  });

  test('a target carries the row and the blind flag', () {
    final row = qsoResultFixture(id: 5);
    final target = QsoVoiceReplayTarget(
      key: const QsoVoiceReplayKey(
        runId: 'run-1',
        qsoId: 5,
        content: ReplayContent.both,
      ),
      row: row,
      contestId: 'CQ-WPX',
      blind: true,
    );

    expect(target.row, same(row));
    expect(target.contestId, 'CQ-WPX');
    expect(target.blind, isTrue);
  });
}
