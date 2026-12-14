import 'dart:async';

import 'package:drift/drift.dart';
import 'package:ssb_runner/contest_run/new/contest_my_audio_composer.dart';
import 'package:ssb_runner/contest_run/new/contest_remote_voice.dart';
import 'package:ssb_runner/contest_run/new/contest_state_playback_ports.dart';
import 'package:ssb_runner/contest_run/new/contest_state_ports.dart';
import 'package:ssb_runner/settings/app_settings.dart';

part 'contest_state_change_handler_effect.dart';
part 'contest_state_change_handler_prepared.dart';
part 'contest_state_change_handler_round.dart';
part 'contest_state_change_handler_transmit.dart';

const _defaultTimeoutDuration = Duration(seconds: 10);

/// Identity and services the runner is bound to for one run.
class ContestHandlerCore {
  const new({
    required this.runId,
    required this.timer,
    required this.type,
    required this.dataManager,
  });

  final String runId;
  final ContestTimer timer;
  final ContestType type;
  final ContestDataManager dataManager;
}

/// The collaborators the runner writes through.
class ContestHandlerPorts {
  const new({
    required this.scores,
    required this.answerSource,
    required this.accents,
    required this.dispatch,
  });

  final ScoreManager scores;
  final AnswerSource answerSource;

  /// Per-round accent decisions shared by playback, pre-synthesis, cache keys
  /// and the QSO commit.
  final AccentResolver accents;

  /// Feeds internal completion events back into the coordinator, which applies
  /// them in arrival order against the current state.
  final Future<void> Function(QsoCommand command) dispatch;
}

/// Run-specific options of one runner.
class ContestHandlerOptions {
  const new({
    this.answersExhausted,
    this.retryDelay = _defaultTimeoutDuration,
    this.replayTimerFactory,
  });

  final void Function(String reason)? answersExhausted;
  final Duration retryDelay;

  /// Creates the one pending no-match replay timer. Injectable so tests can
  /// verify the 500 ms boundary without waiting on wall-clock time.
  final Timer Function(Duration delay, void Function() callback)?
  replayTimerFactory;
}

/// The state and lifecycle every part of the runner shares.
///
/// The parts are mixins so a 1000-line domain stays readable without a god
/// object: each one owns a region of the runner and reaches the shared state
/// through this base.
abstract class ContestHandlerBase {
  new({
    required ContestHandlerCore core,
    required ContestHandlerPorts ports,
    required ContestHandlerOptions options,
  }) : _contestRunId = core.runId,
       _contestTimer = core.timer,
       _contestType = core.type,
       _contestDataManager = core.dataManager,
       _scoreManager = ports.scores,
       _answerGenerator = ports.answerSource,
       _accentResolver = ports.accents,
       _dispatch = ports.dispatch,
       _onAnswersExhausted = options.answersExhausted,
       _retryTimeout = options.retryDelay,
       _delayedReplayTimerFactory = options.replayTimerFactory ?? Timer.new;

  final String _contestRunId;
  final ContestTimer _contestTimer;
  final ContestType _contestType;
  final ContestDataManager _contestDataManager;
  final ScoreManager _scoreManager;
  final AnswerSource _answerGenerator;
  final void Function(String reason)? _onAnswersExhausted;
  final Duration _retryTimeout;

  /// Creates the one pending no-match replay timer.
  final Timer Function(Duration delay, void Function() callback)
  _delayedReplayTimerFactory;

  /// Feeds internal completion events back into the coordinator.
  final Future<void> Function(QsoCommand command) _dispatch;
  final AccentResolver _accentResolver;

  bool _disposed = false;

  late final AudioLoader _audioLoader = _contestDataManager.audioLoader;
  late final AudioPlayer _audioPlayer = _contestDataManager.audioPlayer;
  late final AppDatabase _appDatabase = _contestDataManager.appDatabase;
  late final ContestInputHandler _inputHandler =
      _contestDataManager.inputHandler;
  late final String _stationCallsign =
      _contestDataManager.appSettings.stationCallsign;

  late final ContestMyAudioComposer _myAudioComposer = ContestMyAudioComposer(
    loader: _audioLoader,
    settings: _contestDataManager.appSettings,
  );

  late final ContestRemoteVoice _remoteVoice = ContestRemoteVoice(
    loader: _audioLoader,
    settings: _contestDataManager.appSettings,
    type: _contestType,
    accents: _accentResolver,
  );

  Timer? _retryTimer;
  bool _retryArmed = false;
  bool _isPaused = false;

  /// The single pending no-match replay. Only one request may exist at a time;
  /// [_delayedReplayRequest] makes an older timer or an in-flight audio load
  /// observe that it was superseded before it touches the stream.
  Timer? _delayedReplayTimer;
  int _delayedReplayRequest = 0;

  /// Monotonic token for the current transmission. Starting a transmission or
  /// stopping all audio bumps it, so a completion that arrives afterwards is
  /// silently discarded instead of advancing a state the operator left.
  int _txGeneration = 0;

  Completer<void>? _resumeCompleter;

  /// The next-question composition that runs during the sign-off window.
  /// Playback awaits it instead of composing the same audio a second time.
  _PreparedAudioTask? _preparedAudioTask;

  /// Incremented for every new question, so a prepared slot can never leak
  /// into a later round that happens to use the same callsign and accent.
  int _roundGeneration = 0;

  /// Implemented by the transmit part.
  Future<int> _playMyAudio(PlayMyAudio effect);

  /// Implemented by the transmit part.
  Future<void> _playRemoteAudio(PlayRemoteAudio effect, {int? batchGen});

  /// Implemented by the transmit part.
  Future<void> _scheduleDelayedReplay(DelayedRemoteAudio effect);

  /// Implemented by the prepared-audio part.
  String? _preparedKeyForPlayType(
    AudioPlayType playType,
    Map<String, String> pileupAccents,
    String? accentDirOverride,
  );

  /// Implemented by the prepared-audio part.
  Future<void> _prefetchAnswerAudio(
    ContestAnswer answer, {
    required Map<String, String> pileupAccents,
  });

  /// Implemented by the round part.
  Future<void> _commitQso(CommitQso effect);

  /// Implemented by the round part.
  Future<void> _advanceAfterSignOff(AdvanceAfterSignOff effect);

  /// Implemented by the round part.
  Future<void> _abandonAndFetchNext(
    AbandonAndFetchNext effect, {
    int? batchGen,
  });

  void dispose() {
    _disposed = true;
    _isPaused = false;
    _txGeneration++;
    _cancelDelayedReplay();
    _cancelPreparedAudio();
    _completeResumeWaiter();
    _retryTimer?.cancel();
    _retryTimer = null;
    _inputHandler.onInputChanged = null;
  }

  /// Freezes the automatic follow-up timers for the training pause.
  void pause() {
    _isPaused = true;
    _resumeCompleter ??= Completer<void>();
    _cancelDelayedReplay();
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  /// Re-arms the follow-up timer with the full timeout. Paused time must never
  /// be counted as silence.
  void resume() {
    if (!_isPaused) {
      return;
    }
    _isPaused = false;
    _completeResumeWaiter();
    if (_retryArmed) {
      _armRetryTimer();
    }
  }

  void _completeResumeWaiter() {
    final completer = _resumeCompleter;
    _resumeCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  void _cancelPreparedAudio() {
    final task = _preparedAudioTask;
    _preparedAudioTask = null;
    task?.complete(prepared: false);
    _audioPlayer.clearPreparedAudio();
  }

  /// Parks the caller while the session is paused. Audio keeps its active
  /// segment, so waiting here is what prevents a paused run from advancing.
  Future<void> _waitUntilResumed() async {
    while (!_disposed && _isPaused) {
      final completer = _resumeCompleter ??= Completer<void>();
      await completer.future;
    }
  }

  Future<void> _waitAudioNotPlaying() async {
    await _waitUntilResumed();
    while (!_disposed && _audioPlayer.isPlaying()) {
      await _audioPlayer.waitUntilIdle();
      await _waitUntilResumed();
    }
  }

  /// Implemented by the effect part.
  void _armRetryTimer();

  /// Implemented by the effect part.
  void _cancelDelayedReplay();
}

/// The single place where QSO side effects happen.
///
/// It executes the declarative [QsoEffect] list produced by a transition and
/// owns the transaction generation that makes every "wait for our audio, then
/// advance" step cancellable. Nothing else may call the audio player, move the
/// caret or arm the retry timer.
class ContestStateChangeHandler extends ContestHandlerBase
    with _EffectRunner, _Transmitter, _Prefetcher, _RoundRunner {
  new({
    required super.core,
    required super.ports,
    super.options = const ContestHandlerOptions(),
  }) {
    _inputHandler.onInputChanged = _onInputChanged;
  }
}

/// One in-flight next-question pre-synthesis.
///
/// Registered synchronously before any load starts, so a transition that
/// arrives early waits for the same composition instead of processing the
/// question twice.
class _PreparedAudioTask {
  new(this.key);

  final String key;
  final Completer<bool> _ready = Completer<bool>();

  Future<bool> get ready => _ready.future;

  void complete({required bool prepared}) {
    if (!_ready.isCompleted) {
      _ready.complete(prepared);
    }
  }
}
