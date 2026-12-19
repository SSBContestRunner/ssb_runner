import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/audio/pcm_waveform.dart';
import 'package:ssb_runner/audio/qso_voice_replay_service.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/audio/audio_bootstrap.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_state.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';

/// Replay service bound to the run manager's audio devices and settings.
final qsoVoiceReplayServiceProvider = Provider<QsoVoiceReplayService>((ref) {
  final manager = ref.watch(contestManagerProvider);
  return QsoVoiceReplayService(
    audioLoader: manager.audioLoader,
    audioPlayer: manager.audioPlayer,
    appSettings: manager.appSettings,
  );
});

/// Shared one-player voice replay for the live log and listening review.
final qsoVoiceReplayProvider =
    NotifierProvider<QsoVoiceReplayNotifier, QsoVoiceReplayState>(
      QsoVoiceReplayNotifier.new,
    );

class QsoVoiceReplayNotifier extends Notifier<QsoVoiceReplayState> {
  QsoVoiceReplayService? _service;
  var _sessionIdle = true;
  var _token = 0;
  var _noticeSeq = 0;
  QsoVoiceReplayTarget? _target;
  Timer? _ticker;
  Stopwatch? _playStopwatch;
  Duration _duration = Duration.zero;

  @override
  QsoVoiceReplayState build() {
    _service = ref.watch(qsoVoiceReplayServiceProvider);
    _sessionIdle = ref.read(sessionPhaseProvider) == ContestSessionPhase.idle;
    ref.listen(sessionPhaseProvider, (previous, phase) => _onPhase(phase));
    ref.onDispose(() {
      _token++;
      _stopTicker();
      if (_sessionIdle) _service?.finish();
    });
    return const QsoVoiceReplayState();
  }

  void _onPhase(ContestSessionPhase phase) {
    final idle = phase == ContestSessionPhase.idle;
    if (_sessionIdle && idle) return;
    _sessionIdle = idle;
    if (idle || _target == null) return;

    // A training run took the player over: drop the replay UI state without
    // touching the contest audio.
    _token++;
    _stopTicker();
    _target = null;
    _service?.abandon();
    if (ref.mounted) state = const QsoVoiceReplayState();
  }

  /// Live-log entry: replays the complete call/59/exchange set.
  void play(QsoResult row) {
    if (!row.canReplay) return;
    final runId = ref.read(currentRunIdProvider);
    _play(
      QsoVoiceReplayTarget(
        key: QsoVoiceReplayKey(
          runId: runId,
          qsoId: row.id,
          content: ReplayContent.both,
          call: row.correctCall,
        ),
        row: row,
      ),
    );
  }

  /// Listening-review entry with an explicit run, record and content key.
  void playReview(QsoVoiceReplayTarget target, {bool forceRestart = false}) =>
      _play(target, forceRestart: forceRestart);

  /// Restarts the current target from the beginning.
  void restart() {
    final target = _target;
    if (target != null) _play(target, forceRestart: true);
  }

  void _play(QsoVoiceReplayTarget target, {bool forceRestart = false}) {
    if (!_sessionIdle || target.row.isLegacy) return;
    if (!forceRestart && state.key == target.key) {
      stop();
      return;
    }
    final previous = _target;
    final token = ++_token;
    _stopTicker();
    _target = target;
    _duration = Duration.zero;
    if (previous != null) {
      log.info(
        '✕ 打断 ${previous.row.correctCall}',
        tag: 'qso.replay',
        fields: {
          'interrupted': previous.row.correctCall,
          'next': target.row.correctCall,
        },
      );
      _service?.interrupt();
      if (!forceRestart) {
        state = QsoVoiceReplayState(
          key: target.key,
          notice: _notice(
            QsoVoiceReplayNoticeKind.interrupted,
            from: previous.row.correctCall,
            to: target.row.correctCall,
            blind: target.blind,
          ),
          playback: QsoVoicePlayback(blind: target.blind),
        );
      } else {
        state = QsoVoiceReplayState(
          key: target.key,
          playback: QsoVoicePlayback(blind: target.blind),
        );
      }
    } else {
      state = QsoVoiceReplayState(
        key: target.key,
        playback: QsoVoicePlayback(blind: target.blind),
      );
    }
    unawaited(_run(target, token));
  }

  Future<void> _run(QsoVoiceReplayTarget target, int token) async {
    final plan = buildReplayPlan(
      target,
      fallbackContestType: ref.read(contestManagerProvider).contestType,
    );
    if (plan == null) {
      _fail(target, token, QsoVoiceReplayFailure.missingVoice);
      return;
    }
    final ready = await ensureAudioInitialized();
    if (!ref.mounted || token != _token) return;
    if (!ready) {
      _fail(target, token, QsoVoiceReplayFailure.audioUnavailable);
      return;
    }
    await _composeAndPlay(target, plan, token);
  }

  Future<void> _composeAndPlay(
    QsoVoiceReplayTarget target,
    QsoVoiceReplayPlan plan,
    int token,
  ) async {
    final service = _service!
      ..preArmNoiseBed()
      ..prepare();
    final Uint8List pcm;
    try {
      pcm = await service.compose(plan.request);
    } on Object catch (error) {
      log.warn(
        'replay composition failed',
        tag: 'qso.replay',
        fields: {'call': target.row.correctCall, 'error': '$error'},
      );
      _fail(target, token, QsoVoiceReplayFailure.composeFailed);
      return;
    }
    if (!ref.mounted || token != _token) return;
    if (pcm.isEmpty) {
      _fail(target, token, QsoVoiceReplayFailure.emptyAudio);
      return;
    }
    final waveform = PcmWaveform.fromPcm(pcm);
    _duration = waveform.duration;
    log.info(
      '▶ ${target.row.correctCall} ${target.row.serial}',
      tag: 'qso.replay',
      fields: {
        'call': target.row.correctCall,
        'serial': target.row.serial,
        'accent': plan.request.accentDir,
        'content': target.key.content.id,
      },
    );
    service.play(pcm);
    _playStopwatch = Stopwatch()..start();
    _publishPlayback(
      token,
      QsoVoicePlayback(
        clip: QsoVoiceReplayClipInfo(waveform: waveform),
        blind: target.blind,
      ),
    );
    _startTicker(token);
    while (token == _token && service.isPlaying) {
      await service.waitUntilIdle();
    }
    if (!ref.mounted || token != _token) return;
    _finishState(token);
  }

  void _startTicker(int token) {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (token != _token || !ref.mounted) return;
      final position = _currentPosition();
      final clamped = position > _duration ? _duration : position;
      final current = state;
      final playback = current.playback;
      if (playback.clip == null) return;
      state = QsoVoiceReplayState(
        key: current.key,
        notice: current.notice,
        playback: playback.copyWith(position: clamped),
      );
    });
  }

  Duration _currentPosition() {
    final player = ref.read(contestManagerProvider).audioPlayer;
    return player.playbackPosition ?? _playStopwatch?.elapsed ?? Duration.zero;
  }

  void _publishPlayback(int token, QsoVoicePlayback playback) {
    if (token != _token || !ref.mounted) return;
    state = QsoVoiceReplayState(
      key: state.key,
      notice: state.notice,
      playback: playback,
    );
  }

  void _fail(
    QsoVoiceReplayTarget target,
    int token,
    QsoVoiceReplayFailure failure,
  ) {
    log.warn(
      'replay skipped: ${failure.name}',
      tag: 'qso.replay',
      fields: {'call': target.row.correctCall, 'failure': failure.name},
    );
    if (token != _token || !ref.mounted) return;
    _stopTicker();
    _target = null;
    _service?.finish();
    _noticeSeq++;
    state = QsoVoiceReplayState(
      notice: _notice(
        QsoVoiceReplayNoticeKind.failed,
        from: target.row.correctCall,
        blind: target.blind,
      ),
      playback: QsoVoicePlayback(blind: target.blind, failure: failure),
    );
  }

  void stop() {
    final target = _target;
    if (target == null) return;
    _token++;
    _stopTicker();
    _target = null;
    log.info(
      '✕ 打断 ${target.row.correctCall}',
      tag: 'qso.replay',
      fields: {'call': target.row.correctCall},
    );
    _service
      ?..interrupt()
      ..finish();
    state = QsoVoiceReplayState(
      notice: _notice(
        QsoVoiceReplayNoticeKind.stopped,
        from: target.row.correctCall,
        blind: target.blind,
      ),
      playback: QsoVoicePlayback(blind: target.blind),
    );
  }

  /// Stops a replay that belongs to [runId] and leaves any other target alone.
  ///
  /// Review pages call this from a deferred callback after they unmount, so it
  /// also has to survive a container that is already gone.
  void stopIfOwnedBy(String runId) {
    if (!ref.mounted) return;
    if (state.key?.runId == runId) stop();
  }

  void _finishState(int token) {
    if (token != _token || !ref.mounted) return;
    _stopTicker();
    _target = null;
    state = const QsoVoiceReplayState();
    _service?.finish();
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
    _playStopwatch?.stop();
    _playStopwatch = null;
  }

  QsoVoiceReplayNotice _notice(
    QsoVoiceReplayNoticeKind kind, {
    required String from,
    required bool blind,
    String to = '',
  }) {
    _noticeSeq++;
    return QsoVoiceReplayNotice(
      seq: _noticeSeq,
      kind: kind,
      calls: QsoVoiceReplayCalls(fromCall: from, toCall: to),
      blind: blind,
    );
  }
}
