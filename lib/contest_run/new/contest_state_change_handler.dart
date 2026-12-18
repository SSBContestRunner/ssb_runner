// Private named parameters cannot use initializing formals, so the constructor
// assigns them explicitly.
// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:drift/drift.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/audio_player.dart';
import 'package:ssb_runner/audio/mix_pileup.dart';
import 'package:ssb_runner/audio/payload_to_audio.dart';
import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/audio/pileup_timing.dart';
import 'package:ssb_runner/audio/ssb_frequency_shift.dart';
import 'package:ssb_runner/audio/ssb_passband.dart';
import 'package:ssb_runner/common/concat_bytes.dart';
import 'package:ssb_runner/contest_run/new/contest_answer_generator.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_timer.dart';
import 'package:ssb_runner/contest_run/qso_duplicates.dart';
import 'package:ssb_runner/contest_run/score_manager.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/qso_effect.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/session_random.dart';
import 'package:ssb_runner/training/training_profile.dart';

const _defaultTimeoutDuration = Duration(seconds: 10);

/// Outcome of trying to enqueue one of our own transmissions.
enum _MyAudioOutcome { queued, empty, stale, failed }

/// The single place where QSO side effects happen.
///
/// It executes the declarative [QsoEffect] list produced by a transition and
/// owns the transaction generation that makes every "wait for our audio, then
/// advance" step cancellable. Nothing else may call the audio player, move the
/// caret or arm the retry timer.
class ContestStateChangeHandler {
  new({
    required String contestRunId,
    required ContestTimer contestTimer,
    required ContestType contestType,
    required ContestDataManager contestDataManager,
    required ScoreManager scoreManager,
    required int audioSeed,
    required TrainingDifficulty difficulty,
    required AnswerSource contestAnswerGenerator,
    required AccentPolicy accentPolicy,
    required Future<void> Function(QsoCommand command) dispatch,
    AccentResolver? accentResolver,
    void Function(String reason)? onAnswersExhausted,
    Duration retryTimeout = _defaultTimeoutDuration,
    Timer Function(Duration delay, void Function() callback)?
    delayedReplayTimerFactory,
  }) : _contestRunId = contestRunId,
       _contestTimer = contestTimer,
       _contestType = contestType,
       _contestDataManager = contestDataManager,
       _scoreManager = scoreManager,
       _audioSeed = audioSeed,
       _difficulty = difficulty,
       _accentResolver =
           accentResolver ??
           AccentResolver(
             policy: accentPolicy,
             lookupDxccId: contestDataManager.dxccManager.findCallsignDxccId,
           ),
       _answerGenerator = contestAnswerGenerator,
       _onAnswersExhausted = onAnswersExhausted,
       _retryTimeout = retryTimeout,
       _delayedReplayTimerFactory = delayedReplayTimerFactory ?? Timer.new,
       _dispatch = dispatch {
    _inputHandler.onInputChanged = _onInputChanged;
  }

  final String _contestRunId;
  final ContestTimer _contestTimer;
  final ContestType _contestType;
  final ContestDataManager _contestDataManager;
  final ScoreManager _scoreManager;
  final int _audioSeed;
  final TrainingDifficulty _difficulty;
  final AnswerSource _answerGenerator;
  final void Function(String reason)? _onAnswersExhausted;
  final Duration _retryTimeout;

  /// Creates the one pending no-match replay timer. Injectable so tests can
  /// verify the 500 ms boundary without waiting on wall-clock time.
  final Timer Function(Duration delay, void Function() callback)
  _delayedReplayTimerFactory;

  /// Feeds internal completion events back into the coordinator, which applies
  /// them in arrival order against the current state.
  final Future<void> Function(QsoCommand command) _dispatch;
  bool _disposed = false;

  late final AudioLoader _audioLoader = _contestDataManager.audioLoader;
  late final AudioPlayer _audioPlayer = _contestDataManager.audioPlayer;
  late final String _stationCallsign =
      _contestDataManager.appSettings.stationCallsign;
  late final AppDatabase _appDatabase = _contestDataManager.appDatabase;
  late final ContestInputHandler _inputHandler =
      _contestDataManager.inputHandler;

  late final AppSettings _appSettings = _contestDataManager.appSettings;

  /// Per-round accent decisions shared by playback, pre-synthesis, cache keys
  /// and the QSO commit.
  final AccentResolver _accentResolver;

  Timer? _retryTimer;
  bool _retryArmed = false;
  bool _isPaused = false;

  /// The single pending no-match replay. Only one request may exist at a time;
  /// [_delayedReplayRequest] makes an older timer or an in-flight audio load
  /// observe that it was superseded before it touches the stream.
  Timer? _delayedReplayTimer;
  int _delayedReplayRequest = 0;

  /// Value key of the active unmatched Enter readback request:
  /// `(roundGeneration, editRevision, call, exchange)`. While set, repeated
  /// identical Enter presses coalesce into the same request no matter which
  /// stage it is in (composition, own playback, 500 ms hold, group loading).
  (int, int, String, String)? _unmatchedReplayKey;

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

  void _completeResumeWaiter() {
    final completer = _resumeCompleter;
    _resumeCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  void dispose() {
    _disposed = true;
    _isPaused = false;
    _txGeneration++;
    _cancelDelayedReplay(reason: 'disposed');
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
    _cancelDelayedReplay(reason: 'paused');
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

  // region effect execution

  /// Executes every effect of one transition, in order.
  ///
  /// Invocations are not chained: a stop or a new transmission must be able to
  /// interrupt an effect list that is waiting for audio, which the transaction
  /// generation (the "batch token") makes safe. Effects are split in two:
  ///
  /// * **cancellable** effects (audio, focus, timers, round skipping) are
  ///   skipped once an `Esc` or a newer transmission bumped [_txGeneration], so
  ///   a stopped clip can never trigger the wrong follow-up;
  /// * **mandatory** effects ([CommitQso], [ClearInput], [AdvanceAfterSignOff],
  ///   [StopAudio]) always run, so a signed-off QSO is never lost and the
  ///   machine never parks in the sign-off state.
  Future<void> runEffects(List<QsoEffect> effects) async {
    // The unmatched Enter readback is its own single-effect batch. Compare its
    // value key with the active request before touching any timer, so a repeat
    // of the same draft coalesces instead of cancelling and restarting itself.
    if (effects.length == 1 && effects.single is SendUnmatchedCallThenReplay) {
      _acceptUnmatchedCallThenReplay(
        effects.single as SendUnmatchedCallThenReplay,
      );
      return;
    }
    // Any other new transition invalidates a pending no-match replay unless it
    // is the transition that schedules one. Relying on `_txGeneration` alone
    // would miss consecutive submissions that never transmitted our audio.
    if (!effects.any((effect) => effect is DelayedRemoteAudio)) {
      final hadUnmatched = _cancelDelayedReplay();
      // A new batch owns the listening timeout again. If the readback had
      // suspended it, restore it unless a pause/dispose or a later
      // UpdateRetryTimer in this same batch supersedes the decision.
      if (hadUnmatched && _retryArmed && !_isPaused && !_disposed) {
        _armRetryTimer();
      }
    }
    int? batchGen;
    for (final effect in effects) {
      if (!_isMandatoryEffect(effect)) {
        if (_disposed) {
          return;
        }
        if (batchGen != null && batchGen != _txGeneration) {
          continue;
        }
      }
      if (effect is PlayMyAudio) {
        batchGen = await _playMyAudio(effect);
        continue;
      }
      await _runEffect(effect, batchGen: batchGen);
    }
  }

  /// Whether [effect] must run even after Esc, a new transmission or dispose.
  bool _isMandatoryEffect(QsoEffect effect) =>
      effect is CommitQso ||
      effect is ClearInput ||
      effect is AdvanceAfterSignOff ||
      effect is StopAudio;

  Future<void> _runEffect(QsoEffect effect, {int? batchGen}) async {
    await _waitUntilResumed();
    if (_disposed && !_isMandatoryEffect(effect)) {
      return;
    }

    switch (effect) {
      case PlayMyAudio():
        // Handled directly by [runEffects] so its generation becomes the batch
        // token; kept exhaustive here for safety.
        break;
      case PlayRemoteAudio():
        await _playRemoteAudio(effect, batchGen: batchGen);
      case DelayedRemoteAudio():
        _scheduleDelayedReplay(effect);
      case SendUnmatchedCallThenReplay():
        // Handled directly at the top of [runEffects] so the request is
        // accepted synchronously before any cancellation.
        break;
      case StopAudio():
        _txGeneration++;
        _audioPlayer.resetStream();
      case MoveFocus(:final target):
        _applyMoveFocus(target);
      case ClearInput():
        _inputHandler.clear();
      case UpdateRetryTimer(:final policy):
        _applyRetryTimer(policy);
      case CommitQso():
        await _commitQso(effect);
      case AdvanceAfterSignOff():
        await _advanceAfterSignOff(effect);
      case AbandonAndFetchNext():
        await _abandonAndFetchNext(effect, batchGen: batchGen);
      case NotifyIgnoredShortcut():
        break;
    }
  }

  /// Moves the caret to [target]; callsign focus needs no input-stream cue.
  void _applyMoveFocus(QsoFocusTarget target) {
    if (target == QsoFocusTarget.exchange) {
      _inputHandler.requestFocusExchange();
    }
  }

  /// Arms or cancels the listening timeout that asks the caller to repeat.
  void _applyRetryTimer(RetryTimerPolicy policy) {
    _retryArmed = policy == RetryTimerPolicy.arm;
    if (_retryArmed) {
      _armRetryTimer();
    } else {
      _retryTimer?.cancel();
      _retryTimer = null;
    }
  }

  /// Enqueues one of our transmissions and returns its generation.
  ///
  /// Composition is awaited, but playback is not: the caller continues with the
  /// rest of the effect list (clear, commit, prefetch) while the clip plays. A
  /// completion callback, if any, is observed off the critical path.
  Future<int> _playMyAudio(PlayMyAudio effect) async {
    final generation = ++_txGeneration;
    log.debug(
      'transmission started',
      tag: 'contest.tx',
      fields: <String, Object?>{
        'txGen': generation,
        'spec': effect.spec.runtimeType.toString(),
        'postDelayMs': effect.postDelay.inMilliseconds,
      },
    );

    final outcome = await _queueMyAudio(
      spec: effect.spec,
      generation: generation,
      isStillValid: () => true,
      checkPaused: false,
      logFields: {'txGen': generation},
    );
    if (outcome == _MyAudioOutcome.failed || outcome == _MyAudioOutcome.stale) {
      return generation;
    }

    final onComplete = effect.onComplete;
    if (onComplete != null) {
      unawaited(
        _watchTxCompletion(
          generation: generation,
          postDelay: effect.postDelay,
          onComplete: onComplete,
        ),
      );
    }
    return generation;
  }

  /// Composes [spec] and enqueues it as our own transmission.
  ///
  /// Shared by normal transmissions and the unmatched Enter readback. Callers
  /// bind the transaction generation before composing and re-check it after
  /// the await, so a stop, pause, dispose or newer request can never enqueue
  /// stale audio.
  Future<_MyAudioOutcome> _queueMyAudio({
    required MyAudioSpec spec,
    required int generation,
    required bool Function() isStillValid,
    required bool checkPaused,
    Map<String, Object?> logFields = const <String, Object?>{},
  }) async {
    if (checkPaused && (_disposed || _isPaused || !isStillValid())) {
      return _MyAudioOutcome.stale;
    }
    final loadWatch = Stopwatch()..start();
    Uint8List pcm;
    try {
      pcm = await _composeMyAudio(spec);
    } on Object catch (error, stackTrace) {
      // Audio is presentation only: a failed clip must never block the QSO.
      log.error(
        'Failed to compose my audio',
        tag: 'contest.state',
        fields: {...logFields, 'spec': spec.runtimeType.toString()},
        error: error,
        stackTrace: stackTrace,
      );
      return _MyAudioOutcome.failed;
    }
    if (_disposed ||
        generation != _txGeneration ||
        !isStillValid() ||
        (checkPaused && _isPaused)) {
      return _MyAudioOutcome.stale;
    }
    if (pcm.isEmpty) {
      log.debug(
        'my audio empty',
        tag: 'contest.state',
        fields: {...logFields, 'spec': spec.runtimeType.toString()},
      );
    }

    _audioPlayer.addAudioData(
      pcm,
      isResetCurrentStream: true,
      isMyAudio: true,
      loadMs: loadWatch.elapsedMilliseconds,
    );
    return pcm.isEmpty ? _MyAudioOutcome.empty : _MyAudioOutcome.queued;
  }

  /// Waits for one transmission to finish, then routes its completion event.
  ///
  /// Runs off the effect loop so a long clip never delays the mandatory effects
  /// that follow it. Any stop, Esc or newer transmission bumps the generation
  /// and silently cancels this watcher.
  Future<void> _watchTxCompletion({
    required int generation,
    required Duration postDelay,
    required QsoCommand onComplete,
  }) async {
    await _waitAudioNotPlaying();
    if (_disposed || generation != _txGeneration) {
      return;
    }
    if (postDelay > Duration.zero) {
      await Future<void>.delayed(postDelay);
      await _waitUntilResumed();
      if (_disposed || generation != _txGeneration) {
        return;
      }
    }
    if (_disposed) {
      return;
    }
    await _dispatch(onComplete);
  }

  Future<void> _playRemoteAudio(PlayRemoteAudio effect, {int? batchGen}) async {
    if (batchGen != null && batchGen != _txGeneration) {
      return;
    }
    try {
      await _playAudioByPlayType(
        effect.playType,
        targetCall: effect.targetCall,
        isResetAudioStream: effect.resetStream,
        accentDirOverride: effect.accentDir,
        pileupAccents: effect.pileupAccents,
        batchGen: batchGen,
      );
    } on Object catch (error, stackTrace) {
      log.error(
        'Failed to play state change audio',
        tag: 'contest.state',
        fields: {'to': effect.playType.runtimeType.toString()},
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  // endregion

  // region my audio composition

  Future<Uint8List> _composeMyAudio(MyAudioSpec spec) {
    final phonicType = _appSettings.phonicType;
    Future<Uint8List> loadCommon(String fileName) => _audioLoader.loadAudio(
      myAudioAccentDir,
      CommonPayload(fileName: fileName),
    );
    Future<Uint8List> loadCall(String call) => _audioLoader.loadAudio(
      myAudioAccentDir,
      CallsignPayload(callsign: call, phonicType: phonicType),
    );

    switch (spec) {
      case MyCq():
        return () async {
          final pieces = await Future.wait([
            loadCommon('CQ.mp3'),
            loadCall(_stationCallsign),
          ]);
          return await concatUint8List(pieces);
        }();
      case MyAgn():
        return loadCommon('AGN.mp3');
      case MyNoCopy():
        return loadCommon('NO_COPY.mp3');
      case MyCall():
        return loadCall(_stationCallsign);
      case MyBefore():
        return loadCommon('BEFORE.mp3');
      case MyHisCall(:final call):
        return loadCall(call);
      case MyCallAndExchange(:final call, :final myExchange):
        return () async {
          final pieces = await Future.wait([
            loadCall(call),
            loadCommon('EXCH.mp3'),
            loadCall(myExchange),
          ]);
          return await concatUint8List(pieces);
        }();
      case MyExchangeOnly(:final myExchange):
        return () async {
          final pieces = await Future.wait([
            loadCommon('EXCH.mp3'),
            loadCall(myExchange),
          ]);
          return await concatUint8List(pieces);
        }();
      case MyTu(:final correctedCall):
        return () async {
          final pieces = await Future.wait([
            if (correctedCall != null) loadCall(correctedCall),
            loadCommon('TU_QRZ.mp3'),
          ]);
          return await concatUint8List(pieces);
        }();
    }
  }

  // endregion

  // region remote audio

  /// Loads one callsign spoken in the active phonic type.
  Future<Uint8List> _loadCallsign(String assetDir, String callsign) {
    return _audioLoader.loadAudio(
      assetDir,
      CallsignPayload(callsign: callsign, phonicType: _appSettings.phonicType),
    );
  }

  bool _isPlaybackStale({
    required int roundGeneration,
    required int txGeneration,
    required int? batchGen,
  }) =>
      _roundGeneration != roundGeneration ||
      _txGeneration != txGeneration ||
      (batchGen != null && batchGen != _txGeneration);

  /// Consumes a matching pre-synthesized audio task if one is registered.
  ///
  /// Returns `true` when the caller should return immediately — either
  /// because the prepared audio was queued or because the transmission
  /// became stale while awaiting preparation. Returns `false` to fall back
  /// to the live path.
  Future<bool> _tryConsumePreparedAudio(
    AudioPlayType playType, {
    required Map<String, String> pileupAccents,
    required String? accentDirOverride,
    required int roundGeneration,
    required int txGeneration,
    required int? batchGen,
  }) async {
    final task = _preparedAudioTask;
    if (task == null) {
      return false;
    }
    final preparedKey = _preparedKeyForPlayType(
      playType,
      pileupAccents,
      accentDirOverride,
    );
    if (preparedKey != task.key) {
      return false;
    }
    _preparedAudioTask = null;
    final ready = await task.ready;
    if (_disposed ||
        _isPlaybackStale(
          roundGeneration: roundGeneration,
          txGeneration: txGeneration,
          batchGen: batchGen,
        )) {
      return true;
    }
    if (ready && _audioPlayer.addPreparedAudio(task.key)) {
      return true;
    }
    // A failed preparation falls back to the normal path; make sure the
    // half-filled slot cannot be consumed later.
    _audioPlayer.clearPreparedAudio(task.key);
    return false;
  }

  Future<void> _playAudioByPlayType(
    AudioPlayType playType, {
    required String targetCall,
    bool isResetAudioStream = false,
    String? accentDirOverride,
    Map<String, String> pileupAccents = const {},
    int? batchGen,
    bool usePrepared = true,
    bool Function()? isStillValid,
  }) async {
    final roundGeneration = _roundGeneration;
    final txGeneration = _txGeneration;
    // Own audio never consults the DXCC table; a pinned accent and an already
    // locked caller both resolve without a lookup. Only an unresolved incoming
    // caller reaches the per-round resolver.
    String resolveAssetDir({required bool isMe, required String speaker}) {
      if (isMe) return myAudioAccentDir;
      return accentDirOverride ?? _accentResolver.resolveIncoming(speaker);
    }

    // The next question may already be fully synthesised from the previous
    // sign-off window. Only a registered task can reuse it, so a run without
    // pre-synthesis never builds a key (and never resolves accents here).
    if (usePrepared &&
        await _tryConsumePreparedAudio(
          playType,
          pileupAccents: pileupAccents,
          accentDirOverride: accentDirOverride,
          roundGeneration: roundGeneration,
          txGeneration: txGeneration,
          batchGen: batchGen,
        )) {
      return;
    }

    final loadWatch = Stopwatch()..start();

    // A load can outlive the transmission it belongs to. Re-check the batch
    // token right before queueing, so a remote clip loaded during Esc is dropped
    // instead of playing over the next state.
    void queue(
      Uint8List pcm, {
      bool reset = false,
      bool isMy = false,
      bool levelNormalized = false,
      bool qsbApplied = false,
    }) {
      if (_isPlaybackStale(
        roundGeneration: roundGeneration,
        txGeneration: txGeneration,
        batchGen: batchGen,
      )) {
        return;
      }
      if (isStillValid != null && !isStillValid()) {
        return;
      }
      _audioPlayer.addAudioData(
        pcm,
        isResetCurrentStream: reset,
        isMyAudio: isMy,
        isLevelNormalized: levelNormalized,
        isQsbApplied: qsbApplied,
        loadMs: loadWatch.elapsedMilliseconds,
      );
    }

    switch (playType) {
      case NoPlay():
        // play nothing
        break;
      case PlayExchange():
        final assetDir = resolveAssetDir(
          isMe: playType.isMe,
          speaker: targetCall,
        );
        final rstAudioFileName = obtainRstAudioFileName(playType.isMe);

        final pieces = await Future.wait(<Future<Uint8List>>[
          _audioLoader.loadAudio(
            assetDir,
            CommonPayload(fileName: rstAudioFileName),
          ),
          _audioLoader.loadAudio(
            assetDir,
            CallsignPayload(
              callsign: _contestType.formatExchangeForAudio(
                playType.exchangeToPlay,
              ),
              phonicType: _appSettings.phonicType,
            ),
          ),
        ]);

        final pcmData = await concatUint8List(pieces);

        queue(pcmData, reset: isResetAudioStream, isMy: playType.isMe);
      case PlayCallExchange():
        final assetDir = resolveAssetDir(
          isMe: playType.isMe,
          speaker: targetCall,
        );
        final pieces = await Future.wait(<Future<Uint8List>>[
          _audioLoader.loadAudio(
            assetDir,
            CallsignPayload(
              callsign: playType.call,
              phonicType: _appSettings.phonicType,
            ),
          ),
          _audioLoader.loadAudio(
            assetDir,
            CommonPayload(
              fileName: obtainRstAudioFileName(
                playType.isMe,
                isCallsignCorrect: false,
              ),
            ),
          ),
          _audioLoader.loadAudio(
            assetDir,
            CallsignPayload(
              callsign: _contestType.formatExchangeForAudio(
                playType.exchangeToPlay,
              ),
              phonicType: _appSettings.phonicType,
            ),
          ),
        ]);

        final pcmData = await concatUint8List(pieces);

        queue(pcmData, reset: isResetAudioStream, isMy: playType.isMe);
      case PlayCall():
        final pcmData = await _loadCallsign(
          resolveAssetDir(isMe: playType.isMe, speaker: playType.callToPlay),
          playType.callToPlay,
        );
        queue(pcmData, reset: isResetAudioStream, isMy: playType.isMe);
      case PlayPileup():
        // Each caller resolves once per round through the shared resolver. A
        // caller locked by the state is reused verbatim, including its US
        // fallback, so a partial re-send never changes a voice.
        final accentDirs = _pileupAccentDirs(playType.calls, pileupAccents);
        final pcm = await _composePileupPcm(
          playType.calls,
          accentDirs,
          roundGeneration: roundGeneration,
        );
        if (pcm == null) {
          break;
        }

        queue(
          pcm,
          reset: isResetAudioStream,
          levelNormalized: true,
          // QSB was already applied per station; the player must not fade the
          // whole mix a second time.
          qsbApplied: true,
        );
      case PlaySearchAndPounce():
        final assetDir = resolveAssetDir(isMe: false, speaker: playType.call);
        final pieces = await Future.wait(<Future<Uint8List>>[
          _audioLoader.loadAudio(
            myAudioAccentDir,
            CommonPayload(fileName: 'CQ.mp3'),
          ),
          _loadCallsign(assetDir, playType.call),
        ]);
        queue(await concatUint8List(pieces), reset: isResetAudioStream);
      case PlayNrRequest():
        final assetDir = resolveAssetDir(isMe: false, speaker: targetCall);
        final pieces = await Future.wait(<Future<Uint8List>>[
          if (playType.includeMyCall)
            _audioLoader.loadAudio(
              assetDir,
              CallsignPayload(
                callsign: _stationCallsign,
                phonicType: _appSettings.phonicType,
              ),
            ),
          _audioLoader.loadAudio(assetDir, CommonPayload(fileName: 'NR.mp3')),
        ]);
        queue(await concatUint8List(pieces), reset: isResetAudioStream);
      case PlayReplyToMyCall():
        final assetDir = resolveAssetDir(isMe: false, speaker: targetCall);
        final pieces = await Future.wait(<Future<Uint8List>>[
          _audioLoader.loadAudio(
            assetDir,
            CallsignPayload(
              callsign: _stationCallsign,
              phonicType: _appSettings.phonicType,
            ),
          ),
          _audioLoader.loadAudio(
            assetDir,
            CommonPayload(
              fileName: obtainRstAudioFileName(false, isCallsignCorrect: false),
            ),
          ),
          _audioLoader.loadAudio(
            assetDir,
            CallsignPayload(
              callsign: _contestType.formatExchangeForAudio(playType.exchange),
              phonicType: _appSettings.phonicType,
            ),
          ),
        ]);
        queue(await concatUint8List(pieces), reset: isResetAudioStream);
      case PlayReceivedTu():
        queue(
          await _audioLoader.loadAudio(
            myAudioAccentDir,
            CommonPayload(fileName: 'TU_QRZ.mp3'),
          ),
          reset: isResetAudioStream,
        );
    }
  }

  // endregion

  // region round commit / abandon

  /// Writes the QSO to the database and updates the score.
  ///
  /// This never waits for audio and is never cancelled by Esc or a newer
  /// transmission, so a signed-off QSO is on screen and in the log immediately.
  /// A failed insert or scoring error is logged and swallowed; it is never
  /// allowed to block [AdvanceAfterSignOff].
  Future<void> _commitQso(CommitQso effect) async {
    if (effect.submitCall.isEmpty || effect.submitExchange.isEmpty) {
      log.warn(
        'QSO skipped: his call or exchange is empty',
        tag: 'contest.state',
        fields: <String, Object?>{
          'call': effect.submitCall,
          'exchange': effect.submitExchange,
        },
      );
    } else {
      try {
        final accentDir =
            effect.accentDir ??
            _accentResolver.resolveIncoming(effect.correctCall);
        final phonicType = _appSettings.phonicType;
        final callPhonicDirs = _audioLoader.resolvePhonicDirs(
          accentDir,
          effect.correctCall,
          phonicType,
        );
        final exchangePhonicDirs = _audioLoader.resolvePhonicDirs(
          accentDir,
          _contestType.formatExchangeForAudio(effect.correctExchange),
          phonicType,
        );

        final submitQso = await _appDatabase.qsoTable.insertReturningOrNull(
          QsoTableCompanion.insert(
            utcInSeconds: _contestTimer.elapseTime.inSeconds,
            runId: _contestRunId,
            stationCallsign: _stationCallsign,
            callsign: effect.submitCall,
            callsignCorrect: effect.correctCall,
            exchange: _contestType.exchangeManager.processExchange(
              effect.submitExchange,
            ),
            exchangeCorrect: effect.correctExchange,
            accentDir: Value(accentDir),
            phonicType: Value(phonicType.name),
            callPhonicDirs: Value(callPhonicDirs.join(',')),
            exchangePhonicDirs: Value(exchangePhonicDirs.join(',')),
          ),
        );

        if (submitQso == null) {
          log.warn('QSO was not inserted', tag: 'contest.state');
        } else {
          final latestQsos =
              await (_appDatabase.qsoTable.select()..where((qsoTable) {
                    return qsoTable.runId.equals(_contestRunId);
                  }))
                  .get();

          final duplicate = isDuplicateQso(latestQsos, submitQso);
          log.info(
            'QSO logged',
            tag: 'contest.qso',
            fields: {
              'runId': _contestRunId,
              'qsoId': submitQso.id,
              'elapsedSeconds': submitQso.utcInSeconds,
              'call': effect.submitCall,
              'exchange': submitQso.exchange,
              'correctCall': effect.correctCall,
              'correctExchange': effect.correctExchange,
              'duplicate': duplicate,
            },
          );
          _scoreManager.addQso(latestQsos, submitQso);
        }
      } on Object catch (error, stackTrace) {
        log.error(
          'failed to log the QSO',
          tag: 'contest.state',
          fields: <String, Object?>{'call': effect.submitCall},
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
  }

  /// Rolls into the next question once the signed-off QSO left the machine.
  ///
  /// The next question is drawn immediately so its clips are pre-synthesised
  /// while the sign-off is still audible; only the transition waits for that
  /// audio to finish (or for Esc to stop it). Never cancelled, so Esc during the
  /// sign-off still leaves the state machine and cannot freeze the run.
  Future<void> _advanceAfterSignOff(AdvanceAfterSignOff effect) async {
    if (_disposed) return;
    final contestAnswer = await _generateNextAnswer(
      workedCallsign: effect.workedCallsign,
    );
    if (contestAnswer == null || _disposed) return;

    final nextPileupAccents = _accentResolver.resolveAll(
      contestAnswer.pileupCallsigns,
    );
    // Use the sign-off window to fetch and decode the next question's clips, so
    // the transition starts from the shared cache instead of the network.
    unawaited(
      _prefetchAnswerAudio(contestAnswer, pileupAccents: nextPileupAccents),
    );

    await _waitAudioNotPlaying();
    if (_disposed) return;
    await _dispatch(
      EvtRoundReplaced(
        nextAnswer: contestAnswer,
        pileupAccents: nextPileupAccents,
        reason: RoundReplaceReason.nextCall,
      ),
    );
  }

  /// F1 (`cq`) / F8 (`noCopy`) in a live round: drop the round without logging
  /// it, then start a fresh question. The abandoned station goes back into the
  /// pool and, in pile-up mode, stays audible as an interferer — except in
  /// `WaitingCallCopy`, where the whole batch is replaced.
  Future<void> _abandonAndFetchNext(
    AbandonAndFetchNext effect, {
    int? batchGen,
  }) async {
    // The CQ / NO COPY clip started in the same effect list already bumped the
    // generation and became this batch's token. Any newer key that stops the
    // audio invalidates the skip, so Esc can never pull in the next question.
    final generation = batchGen ?? _txGeneration;
    _cancelPreparedAudio();
    _retryTimer?.cancel();
    _retryTimer = null;

    await _waitAudioNotPlaying();
    if (_disposed || generation != _txGeneration) {
      return;
    }

    final abandonedState = effect.abandonedState;
    final requeuedCallsign = _abandonedCallsign(abandonedState);
    final replacePileup = abandonedState is WaitingCallCopy;
    log.info(
      'round abandoned',
      tag: 'contest.state',
      fields: <String, Object?>{
        'runId': _contestRunId,
        'reason': effect.reason.name,
        'from': '${abandonedState.runtimeType}',
        'requeuedCallsign': requeuedCallsign,
        'replacePileup': replacePileup,
      },
    );

    final contestAnswer = await _generateNextAnswer(
      requeueCallsign: requeuedCallsign,
      replacePileup: replacePileup,
    );
    if (contestAnswer == null || _disposed || generation != _txGeneration) {
      return;
    }

    final pileupAccents = _accentResolver.resolveAll(
      contestAnswer.pileupCallsigns,
    );
    await _dispatch(
      EvtRoundReplaced(
        nextAnswer: contestAnswer,
        pileupAccents: pileupAccents,
        reason: effect.reason == AbandonReason.cq
            ? RoundReplaceReason.abandonCq
            : RoundReplaceReason.noCopy,
      ),
    );
  }

  /// The station currently being worked or heard, or null outside a question.
  String? _abandonedCallsign(SingleCallRunState state) => switch (state) {
    WaitingCallCopy s => s.currentCallAnswer,
    HeRepeatingCall s => s.currentCallAnswer,
    HeAskingMyExchange s => s.currentCallAnswer,
    WaitingHisExchange s => s.currentCallAnswer,
    SendingMyReport s => s.currentCallAnswer,
    SpListeningCq s => s.currentCallAnswer,
    SpWaitingHisExchange s => s.currentCallAnswer,
    _ => null,
  };

  // endregion

  // region delayed replay

  bool _isUnmatchedReplayValid(int request, (int, int, String, String) key) =>
      !_disposed &&
      !_isPaused &&
      request == _delayedReplayRequest &&
      _unmatchedReplayKey == key &&
      key.$1 == _roundGeneration;

  void _logUnmatched({
    required String stage,
    required int round,
    required int request,
    required (int, int, String, String)? key,
    String? reason,
    Map<String, Object?> extra = const <String, Object?>{},
  }) {
    log.debug(
      'unmatched call replay',
      tag: 'contest.replay',
      fields: <String, Object?>{
        'stage': stage,
        'round': round,
        'request': request,
        if (key != null) ...{
          'editRevision': key.$2,
          'call': key.$3,
          'exchange': key.$4,
        },
        'reason': ?reason,
        ...extra,
      },
    );
  }

  /// Drops the pending no-match replay and makes every in-flight copy of it
  /// observe that it was superseded. Returns whether an unmatched readback
  /// request was active.
  bool _cancelDelayedReplay({String reason = 'superseded'}) {
    final key = _unmatchedReplayKey;
    final request = _delayedReplayRequest;
    if (key != null) {
      _logUnmatched(
        stage: 'cancelled',
        round: key.$1,
        request: request,
        key: key,
        reason: reason,
      );
    }
    _unmatchedReplayKey = null;
    _delayedReplayRequest++;
    _delayedReplayTimer?.cancel();
    _delayedReplayTimer = null;
    return key != null;
  }

  /// Synchronously validates and registers one unmatched Enter readback.
  ///
  /// Must run before the old cancellation logic: an identical draft is
  /// coalesced while the request is still valid in any stage; a different
  /// draft first invalidates the old request and then starts a fresh one.
  void _acceptUnmatchedCallThenReplay(SendUnmatchedCallThenReplay effect) {
    final snapshot = effect.input;
    final round = _roundGeneration;
    final key = (
      round,
      snapshot.editRevision,
      snapshot.call,
      snapshot.exchange,
    );
    if (_disposed || _isPaused) {
      _logUnmatched(
        stage: 'cancelled',
        round: round,
        request: _delayedReplayRequest,
        key: key,
        reason: _disposed ? 'disposed' : 'paused',
      );
      return;
    }
    if (snapshot.editRevision != _inputHandler.editRevision) {
      _logUnmatched(
        stage: 'cancelled',
        round: round,
        request: _delayedReplayRequest,
        key: key,
        reason: 'staleSnapshot',
      );
      return;
    }
    final currentRequest = _delayedReplayRequest;
    if (_unmatchedReplayKey == key &&
        _isUnmatchedReplayValid(currentRequest, key)) {
      _logUnmatched(
        stage: 'coalesced',
        round: round,
        request: currentRequest,
        key: key,
      );
      return;
    }

    // A different value key (or an older timer-only replay) is superseded.
    _cancelDelayedReplay(reason: 'replaced');
    final request = _delayedReplayRequest;
    _unmatchedReplayKey = key;
    // Hold the 10 s listening timeout while our readback and the replay that
    // follows it run; it is restored when this request settles or is cancelled.
    _retryTimer?.cancel();
    _retryTimer = null;
    _logUnmatched(stage: 'accepted', round: round, request: request, key: key);

    final generation = ++_txGeneration;
    unawaited(_runUnmatchedCallThenReplay(effect, request, key, generation));
  }

  Future<void> _runUnmatchedCallThenReplay(
    SendUnmatchedCallThenReplay effect,
    int request,
    (int, int, String, String) key,
    int generation,
  ) async {
    bool isValid() => _isUnmatchedReplayValid(request, key);
    final outcome = await _queueMyAudio(
      spec: MyHisCall(call: effect.input.call),
      generation: generation,
      isStillValid: isValid,
      checkPaused: true,
      logFields: {'round': key.$1, 'request': request},
    );
    if (outcome == _MyAudioOutcome.stale) {
      return;
    }
    if (outcome == _MyAudioOutcome.failed || outcome == _MyAudioOutcome.empty) {
      if (!isValid()) {
        return;
      }
      _releaseUnmatchedReplay(
        request,
        key,
        stage: 'cancelled',
        reason: outcome == _MyAudioOutcome.failed
            ? 'composeFailed'
            : 'emptyPcm',
      );
      return;
    }
    if (!isValid()) {
      return;
    }
    _logUnmatched(
      stage: 'callQueued',
      round: key.$1,
      request: request,
      key: key,
    );
    unawaited(_watchUnmatchedCallFinished(effect, request, key));
  }

  /// Waits off the command queue until our readback really finished, then
  /// starts the single 500 ms hold before the whole-group replay.
  Future<void> _watchUnmatchedCallFinished(
    SendUnmatchedCallThenReplay effect,
    int request,
    (int, int, String, String) key,
  ) async {
    bool isValid() => _isUnmatchedReplayValid(request, key);
    await _waitAudioNotPlaying();
    if (!isValid()) {
      return;
    }
    _logUnmatched(
      stage: 'callFinished',
      round: key.$1,
      request: request,
      key: key,
    );
    final replay = effect.replay;
    _startDelayedReplayTimer(
      replay,
      isValid,
      onTimerFired: () {
        _logUnmatched(
          stage: 'loading',
          round: key.$1,
          request: request,
          key: key,
        );
      },
      onValidFinished: (succeeded) {
        _releaseUnmatchedReplay(
          request,
          key,
          stage: 'finished',
          reason: succeeded ? null : 'loadFailed',
        );
      },
    );
    _logUnmatched(
      stage: 'scheduled',
      round: key.$1,
      request: request,
      key: key,
      extra: {'delayMs': replay.delay.inMilliseconds},
    );
  }

  /// Releases a still-valid unmatched request and restores the 10 s retry
  /// timer exactly once. Invalid (superseded) requests do nothing, so an old
  /// finally can never clear a newer key or override a newer timer decision.
  void _releaseUnmatchedReplay(
    int request,
    (int, int, String, String) key, {
    required String stage,
    String? reason,
  }) {
    if (!_isUnmatchedReplayValid(request, key)) {
      return;
    }
    _logUnmatched(
      stage: stage,
      round: key.$1,
      request: request,
      key: key,
      reason: reason,
    );
    _unmatchedReplayKey = null;
    _delayedReplayRequest++;
    _delayedReplayTimer?.cancel();
    _delayedReplayTimer = null;
    if (_retryArmed && !_isPaused && !_disposed) {
      _armRetryTimer();
    }
  }

  /// Cancels any previous request, then schedules the one replay a no-match
  /// decision is allowed to own (semicolon / F2 / F5 legacy path).
  void _scheduleDelayedReplay(DelayedRemoteAudio effect) {
    final hadUnmatched = _cancelDelayedReplay();
    if (hadUnmatched && _retryArmed && !_isPaused && !_disposed) {
      _armRetryTimer();
    }
    final request = _delayedReplayRequest;
    final round = _roundGeneration;

    bool isValid() =>
        !_disposed &&
        !_isPaused &&
        request == _delayedReplayRequest &&
        round == _roundGeneration;

    _startDelayedReplayTimer(effect, isValid);
  }

  /// Starts the single 500 ms timer for an already established request.
  ///
  /// The unmatched Enter path calls this only after that request's own
  /// readback finished, so it never cancels or restarts itself.
  void _startDelayedReplayTimer(
    DelayedRemoteAudio effect,
    bool Function() isValid, {
    void Function()? onTimerFired,
    void Function(bool succeeded)? onValidFinished,
  }) {
    _delayedReplayTimer?.cancel();
    _delayedReplayTimer = _delayedReplayTimerFactory(effect.delay, () {
      _delayedReplayTimer = null;
      if (!isValid()) {
        return;
      }
      onTimerFired?.call();
      unawaited(
        _playDelayedReplay(effect, isValid, onValidFinished: onValidFinished),
      );
    });
  }

  Future<void> _playDelayedReplay(
    DelayedRemoteAudio effect,
    bool Function() isValid, {
    void Function(bool succeeded)? onValidFinished,
  }) async {
    await _waitUntilResumed();
    if (!isValid()) {
      return;
    }
    var succeeded = true;
    try {
      await _playAudioByPlayType(
        effect.playType,
        targetCall: effect.targetCall,
        isResetAudioStream: true,
        accentDirOverride: effect.accentDir,
        pileupAccents: effect.pileupAccents,
        usePrepared: false,
        isStillValid: isValid,
      );
    } on Object catch (error, stackTrace) {
      succeeded = false;
      log.error(
        'Failed to play the delayed replay',
        tag: 'contest.state',
        fields: {'to': effect.playType.runtimeType.toString()},
        error: error,
        stackTrace: stackTrace,
      );
    }
    if (!isValid()) {
      return;
    }
    if (onValidFinished != null) {
      onValidFinished(succeeded);
      return;
    }
    if (!_retryArmed) {
      return;
    }
    // The replay restarts the listening window, so a quiet round does not
    // repeat 10 s after the decision but 10 s after the replay.
    _armRetryTimer();
  }

  // endregion

  // region retry timer

  void _armRetryTimer() {
    _retryTimer?.cancel();
    _retryTimer = Timer(_retryTimeout, () {
      _retryTimer = null;
      if (_disposed || _isPaused) {
        return;
      }
      unawaited(_dispatch(EvtIdleTimeout()));
    });
  }

  /// Typing must not be interrupted by an automatic re-send, so an edit
  /// restarts the timeout instead of letting it fire mid-copy.
  void _onInputChanged() {
    if (_disposed || _isPaused) {
      return;
    }
    // Typing a new guess must silence a pending full-group replay; the new key
    // press will decide again from scratch.
    _cancelDelayedReplay(reason: 'inputEdited');
    if (!_retryArmed) {
      return;
    }
    _armRetryTimer();
  }

  // endregion

  // region helpers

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

  Uint8List _synthesizePileupStationPcm(
    List<Uint8List> parts, {
    required int hash,
    required double rate,
    required int shiftHz,
    required double timbreDb,
    required double qsbDepth,
    required double qsbPhase,
    required double targetRms,
  }) {
    final difficulty = _difficulty;
    var pcm = _joinPiecesWithGaps(
      parts,
      _letterGapFor(hash, difficulty.pileupLetterGapSamples),
    );
    if (rate != 1.0) {
      pcm = resamplePcmLinear(pcm, rate);
    }
    if (shiftHz != 0) {
      // Small offsets only: shifting an SSB voice by hundreds of hertz
      // destroys intelligibility, and the passband filter then makes the
      // down-shifted station several dB quieter.
      pcm = frequencyShiftPcm(
        pcm,
        shiftHz: shiftHz.toDouble(),
        bandLimit: false,
      );
    }
    if (timbreDb != 0) {
      pcm = applyTimbreTilt(pcm, gainDb: timbreDb);
    }
    if (qsbDepth > 0 && difficulty.qsbRate > 0) {
      pcm = applyQsbEnvelope(
        pcm,
        depth: qsbDepth,
        rate: difficulty.qsbRate,
        phase: qsbPhase,
      );
    }
    // Closed-loop level: normalise *after* every per-station effect, so a
    // resample, shift or EQ can never turn the intended -2 dB into -8 dB.
    return normalizeSpeechPcm(pcm, targetRms: targetRms, peakCeiling: 0.95);
  }

  List<Uint8List> _buildPileupStationPcms(
    List<String> calls,
    List<List<Uint8List>> pieces,
  ) {
    final difficulty = _difficulty;
    final headroom = difficulty.pileupHeadroom;
    final targetHash = _pileupHash(calls.first);
    final targetPcm = _synthesizePileupStationPcm(
      pieces.first,
      hash: targetHash,
      rate: 1,
      shiftHz: 0,
      timbreDb: 0,
      qsbDepth: difficulty.qsbDepth * 0.5,
      qsbPhase: 0,
      targetRms: referenceSpeechRms * headroom,
    );

    final stationPcms = <Uint8List>[targetPcm];
    for (var index = 1; index < pieces.length; index++) {
      final callsign = calls[index];
      final hash = _pileupHash(callsign);
      final gain =
          difficulty.pileupInterfererGains[(index - 1).clamp(
            0,
            difficulty.pileupInterfererGains.length - 1,
          )];
      final rate = 1 + _pileupRateJitter(hash, difficulty.pileupSpeedSpread);
      final shift = index == 1 ? difficulty.pileupFrequencyOffsetHz : 0;
      final timbre = difficulty.pileupTimbreDb * (hash.isEven ? 1 : -1);
      final qsbPhase = (hash % 360) * pi / 180;
      stationPcms.add(
        _synthesizePileupStationPcm(
          pieces[index],
          hash: hash,
          rate: rate,
          shiftHz: shift,
          timbreDb: timbre,
          qsbDepth: difficulty.qsbDepth,
          qsbPhase: qsbPhase,
          targetRms: referenceSpeechRms * gain * headroom,
        ),
      );
    }
    return stationPcms;
  }

  /// Builds the exact PCM a pile-up will play, without queueing it.
  ///
  /// Shared by live playback and the next-question pre-synthesis so both paths
  /// always produce identical bytes.
  Future<Uint8List?> _composePileupPcm(
    List<String> calls,
    List<String> accentDirs, {
    required int roundGeneration,
  }) async {
    final pieces = await Future.wait(<Future<List<Uint8List>>>[
      for (var index = 0; index < calls.length; index++)
        _audioLoader.loadCallsignPieces(
          accentDirs[index],
          CallsignPayload(
            callsign: calls[index],
            phonicType: _appSettings.phonicType,
          ),
        ),
    ]);
    if (pieces.every((parts) => parts.every((part) => part.isEmpty))) {
      return null;
    }

    final difficulty = _difficulty;
    final stationPcms = _buildPileupStationPcms(calls, pieces);

    final drawnGapsMs = SessionRandom.pileupGapsMs(
      audioSeed: _audioSeed,
      difficultyId: difficulty.id,
      roundGeneration: roundGeneration,
      callsigns: calls,
      minGapMs: difficulty.pileupMinGapMs,
      maxGapMs: difficulty.pileupMaxGapMs,
    );
    final timing = planPileupTiming(
      stationSamples: <int>[for (final pcm in stationPcms) pcm.length ~/ 2],
      drawnGapsMs: drawnGapsMs,
      minGapMs: difficulty.pileupMinGapMs,
      playbackRate: difficulty.playbackRate,
    );
    log.debug(
      'pile-up mix',
      tag: 'audio.pileup',
      fields: {
        'stations': stationPcms.length,
        'accents': accentDirs.join(','),
        'gains': difficulty.pileupInterfererGains.join(','),
        'headroom': difficulty.pileupHeadroom,
        'frequencyOffsetHz': difficulty.pileupFrequencyOffsetHz,
        'roundGeneration': roundGeneration,
        'difficulty': difficulty.id,
        'playbackRate': difficulty.playbackRate,
        'drawnGapsMs': drawnGapsMs,
        'startMs': timing.startMs,
        'offsetSamples': timing.offsetSamples,
        'compressed': timing.compressed,
        'estimatedDurationMs': timing.estimatedDurationMs,
      },
    );

    if (stationPcms.length <= 1) {
      return stationPcms.first;
    }

    final interferers = <PileupInterferer>[
      for (var index = 1; index < stationPcms.length; index++)
        PileupInterferer(
          pcm: stationPcms[index],
          gain: 1,
          offsetSamples: timing.offsetSamples[index],
        ),
    ];
    return mixPileup(stationPcms.first, interferers);
  }

  String _accentForCall(String callsign) =>
      _accentResolver.resolveIncoming(callsign);

  List<String> _pileupAccentDirs(
    List<String> calls,
    Map<String, String> accents,
  ) => <String>[
    for (final call in calls)
      accents[call] ?? _accentResolver.resolveIncoming(call),
  ];

  String _pileupKey(List<String> calls, List<String> accentDirs) =>
      '$_roundGeneration|pileup|${[for (var index = 0; index < calls.length; index++) '${calls[index]}@${accentDirs[index]}'].join(',')}';

  /// Key identifying what the next initial playback will contain.
  ///
  /// Returns null for playback types that are not the question audio, so only
  /// the prepared next question can ever be consumed.
  String? _preparedKeyForPlayType(
    AudioPlayType playType,
    Map<String, String> pileupAccents,
    String? accentDirOverride,
  ) {
    switch (playType) {
      case PlayCall():
        if (playType.isMe) {
          return '$_roundGeneration|call|true|${playType.callToPlay}|'
              '$myAudioAccentDir';
        }
        final accent = accentDirOverride ?? _accentForCall(playType.callToPlay);
        return '$_roundGeneration|call|false|${playType.callToPlay}|$accent';
      case PlayPileup():
        return _pileupKey(
          playType.calls,
          _pileupAccentDirs(playType.calls, pileupAccents),
        );
      case PlaySearchAndPounce():
        return '$_roundGeneration|sp|${playType.call}|'
            '${_accentForCall(playType.call)}';
      case PlayExchange():
      case PlayCallExchange():
      case PlayNrRequest():
      case PlayReplyToMyCall():
      case PlayReceivedTu():
      case NoPlay():
        return null;
    }
  }

  String _preparedKeyForAnswer(
    ContestAnswer answer,
    Map<String, String> pileupAccents,
  ) {
    if (answer.isSearchAndPounce) {
      return '$_roundGeneration|sp|${answer.callSign}|'
          '${_accentForCall(answer.callSign)}';
    }
    if (answer.pileupCallsigns.length > 1) {
      return _pileupKey(
        answer.pileupCallsigns,
        _pileupAccentDirs(answer.pileupCallsigns, pileupAccents),
      );
    }
    return '$_roundGeneration|call|false|${answer.callSign}|'
        '${_accentForCall(answer.callSign)}';
  }

  void _cancelPreparedAudio() {
    final task = _preparedAudioTask;
    _preparedAudioTask = null;
    task?.complete(false);
    _audioPlayer.clearPreparedAudio();
  }

  /// Best-effort pre-synthesis of the audio the next state will immediately
  /// play.
  ///
  /// Runs while the sign-off is still audible. The task is registered
  /// synchronously so the transition either consumes the prepared bytes or
  /// waits for them; it never processes the same question twice. Failures are
  /// logged at debug level and fall back to the live path.
  Future<void> _prefetchAnswerAudio(
    ContestAnswer answer, {
    required Map<String, String> pileupAccents,
  }) async {
    final roundGeneration = _roundGeneration;
    _cancelPreparedAudio();
    final key = _preparedKeyForAnswer(answer, pileupAccents);
    final task = _PreparedAudioTask(key);
    _preparedAudioTask = task;

    try {
      final phonicType = _appSettings.phonicType;
      var prepared = false;
      if (answer.isSearchAndPounce) {
        final accent =
            pileupAccents[answer.callSign] ??
            _accentResolver.resolveIncoming(answer.callSign);
        final pieces = await Future.wait(<Future<Uint8List>>[
          _audioLoader.loadAudio(
            myAudioAccentDir,
            CommonPayload(fileName: 'CQ.mp3'),
          ),
          _audioLoader.loadAudio(
            accent,
            CallsignPayload(callsign: answer.callSign, phonicType: phonicType),
          ),
        ]);
        prepared = _audioPlayer.prepareNextAudio(
          await concatUint8List(pieces),
          key: key,
        );
      } else if (answer.pileupCallsigns.length > 1) {
        final accents = _pileupAccentDirs(
          answer.pileupCallsigns,
          pileupAccents,
        );
        final pcm = await _composePileupPcm(
          answer.pileupCallsigns,
          accents,
          roundGeneration: roundGeneration,
        );
        if (_disposed ||
            _roundGeneration != roundGeneration ||
            task.isCompleted) {
          task.complete(false);
          return;
        }
        prepared =
            pcm != null &&
            _audioPlayer.prepareNextAudio(
              pcm,
              key: key,
              isLevelNormalized: true,
              isQsbApplied: true,
            );
      } else {
        final accent =
            pileupAccents[answer.callSign] ??
            _accentResolver.resolveIncoming(answer.callSign);
        final pcm = await _audioLoader.loadAudio(
          accent,
          CallsignPayload(callsign: answer.callSign, phonicType: phonicType),
        );
        prepared = _audioPlayer.prepareNextAudio(pcm, key: key);
      }
      task.complete(prepared);
    } on Object catch (error, stackTrace) {
      task.complete(false);
      log.debug(
        'next answer prefetch failed',
        tag: 'audio.latency',
        fields: <String, Object?>{'call': answer.callSign},
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Produces the next question, or `null` once the answer sequence is
  /// exhausted (in which case the run is finished and the review is shown).
  /// [requeueCallsign] is passed only from the abandon path; [workedCallsign]
  /// is passed after completing a QSO so pile-up mode consumes the worked
  /// caller and retains unworked callers for the next round.
  Future<ContestAnswer?> _generateNextAnswer({
    String? requeueCallsign,
    String? workedCallsign,
    bool replacePileup = false,
  }) async {
    try {
      // A new question gets a fresh phonic-lock round and a fresh accent memo;
      // the prefetch below resolves and locks its callers while the previous
      // sign-off finishes.
      _roundGeneration++;
      _audioLoader.beginRound();
      _accentResolver.beginRound();
      return _answerGenerator.generateAnswer(
        requeueCallsign: requeueCallsign,
        workedCallsign: workedCallsign,
        replacePileup: replacePileup,
      );
    } on AnswerSourceExhausted catch (end) {
      // Finish the final sign-off before stopping audio and saving the review.
      await _waitAudioNotPlaying();
      if (_disposed) return null;
      log.info(
        'Answer sequence completed',
        tag: 'contest',
        fields: {'runId': _contestRunId, 'reason': end.reason},
      );
      _onAnswersExhausted?.call(end.reason);
      return null;
    }
  }

  // endregion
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

  bool get isCompleted => _ready.isCompleted;

  void complete(bool prepared) {
    if (!_ready.isCompleted) {
      _ready.complete(prepared);
    }
  }
}

/// Joins per-character PCM clips with a deterministic silence gap.
Uint8List _joinPiecesWithGaps(List<Uint8List> pieces, int gapSamples) {
  final builder = BytesBuilder();
  final silence = gapSamples > 0 ? Uint8List(gapSamples * 2) : null;
  for (var index = 0; index < pieces.length; index++) {
    builder.add(pieces[index]);
    if (silence != null && index + 1 < pieces.length) {
      builder.add(silence);
    }
  }
  return builder.toBytes();
}

/// Adds a small per-station variation to the base letter gap.
int _letterGapFor(int hash, int base) =>
    base <= 0 ? 0 : base + (hash >> 9) % (base ~/ 2 + 1);

/// Stable per-callsign hash used to derive pile-up parameters.
///
/// A small multiplier keeps the arithmetic inside 2^53, so the result is
/// bit-identical on native and on the web (where `int` is a JS number).
int _pileupHash(String value) {
  var hash = 0;
  for (final code in value.codeUnits) {
    hash = (hash * 31 + code) & 0x7FFFFFFF;
  }
  return hash;
}

/// Deterministic relative speech-rate jitter in +/-[spread].
double _pileupRateJitter(int hash, double spread) {
  final unit = (((hash >> 7) % 1001) / 1000) * 2 - 1;
  return unit * spread;
}
