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
import 'package:ssb_runner/audio/ssb_frequency_shift.dart';
import 'package:ssb_runner/audio/ssb_passband.dart';
import 'package:ssb_runner/common/concat_bytes.dart';
import 'package:ssb_runner/contest_run/new/contest_answer_generator.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_operation_event_handler.dart'
    show AbandonReason;
import 'package:ssb_runner/contest_run/new/contest_timer.dart';
import 'package:ssb_runner/contest_run/score_manager.dart';
import 'package:ssb_runner/contest_run/qso_duplicates.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/audio_play_type.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_event.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state_machine/state_machine.dart';
import 'package:ssb_runner/training/training_profile.dart';

import '../../dxcc/dxcc_manager.dart';

const _defaultTimeoutDuration = Duration(seconds: 10);

class ContestStateChangeHandler {
  final String _contestRunId;
  final ContestTimer _contestTimer;
  final ContestType _contestType;
  final ContestDataManager _contestDataManager;
  final StateMachine<SingleCallRunState, SingleCallRunEvent, Null>
  _stateMachine;
  final ScoreManager _scoreManager;
  final AnswerSource _answerGenerator;
  final void Function(String reason)? _onAnswersExhausted;
  final Duration _retryTimeout;
  bool _disposed = false;

  late final AudioLoader _audioLoader = _contestDataManager.audioLoader;
  late final AudioPlayer _audioPlayer = _contestDataManager.audioPlayer;
  late final String _stationCallsign =
      _contestDataManager.appSettings.stationCallsign;
  late final AppDatabase _appDatabase = _contestDataManager.appDatabase;
  late final ContestInputHandler _inputHandler =
      _contestDataManager.inputHandler;

  late final DxccManager _dxccManager = _contestDataManager.dxccManager;
  late final AppSettings _appSettings = _contestDataManager.appSettings;

  /// Fixed for the whole run: built by [ContestManager.startContest].
  final AccentPolicy _accentPolicy;

  Timer? _retryTimer;
  SingleCallRunState? _retryState;
  SingleCallRunEvent? _retryEvent;
  bool _isPaused = false;

  /// Monotonic token for the current round skip. Every F1/F8 bumps it, so a
  /// skip still waiting for our own clip retires as soon as the operator
  /// presses another key or Esc.
  int _abandonToken = 0;

  /// How many round skips are currently in flight. While > 0 an input edit
  /// must not re-arm the retry timer (the round is changing).
  int _pendingAbandonCount = 0;

  Completer<void>? _resumeCompleter;

  /// The next-question composition that runs during the sign-off window.
  /// Playback awaits it instead of composing the same audio a second time.
  _PreparedAudioTask? _preparedAudioTask;

  /// Incremented for every new question, so a prepared slot can never leak
  /// into a later round that happens to use the same callsign and accent.
  int _roundGeneration = 0;

  ContestStateChangeHandler({
    required this._contestRunId,
    required this._contestTimer,
    required this._contestType,
    required this._contestDataManager,
    required this._stateMachine,
    required this._scoreManager,
    required AnswerSource contestAnswerGenerator,
    this._onAnswersExhausted,
    required this._accentPolicy,
    this._retryTimeout = _defaultTimeoutDuration,
  }) : _answerGenerator = contestAnswerGenerator {
    _inputHandler.onInputChanged = _resetRetryTimer;
  }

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
    _cancelPreparedAudio();
    _completeResumeWaiter();
    _retryTimer?.cancel();
    _inputHandler.onInputChanged = null;
  }

  /// Freezes the automatic follow-up timers for the training pause.
  void pause() {
    _isPaused = true;
    _resumeCompleter ??= Completer<void>();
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
    final state = _retryState;
    if (state != null) {
      _setupRetryTimer(state, _retryEvent);
    }
  }

  // region state change handler
  Future<void> handleToState(
    SingleCallRunState toState, {
    SingleCallRunEvent? event,
  }) async {
    if (_disposed) return;
    _setupRetryTimer(toState, event);
    await _waitUntilResumed();
    if (_disposed) return;

    try {
      await _playAudioByStateChange(toState, event);
    } catch (error, stackTrace) {
      // Audio is presentation only: a failed clip must never block QSO
      // logging or the state-machine follow-up below.
      log.error(
        'Failed to play audio for state change',
        tag: 'contest.state',
        fields: <String, Object?>{'to': '$toState', 'event': '$event'},
        error: error,
        stackTrace: stackTrace,
      );
    }

    if (_disposed) return;
    switch (toState) {
      case ReportMyExchange():
        await _handleReportMyExchange(toState);
        break;
      case QsoEnd():
        // Commit from the state snapshot rather than the live input: this
        // state's sign-off audio loads asynchronously, and the operator may
        // still be editing the fields while it does.
        await _logQsoAndAdvance(
          correctCall: toState.currentCallAnswer,
          correctExchange: toState.currentExchangeAnswer,
          submitCall: toState.correctedCall ?? toState.submitCall,
          submitExchange: toState.submitExchange,
          accentDirOverride: toState.accentDir,
        );
        break;
      case SpQsoEnd():
        // The second Enter commits the QSO; his TU and the next CQ follow.
        // SpQsoEnd carries no copy of the runner's call, so read it here; the
        // submit handler already refuses to enter without it.
        await _logQsoAndAdvance(
          correctCall: toState.currentCallAnswer,
          correctExchange: toState.currentExchangeAnswer,
          submitCall: _inputHandler.hisCall,
          submitExchange: _inputHandler.exchange,
        );
        break;
      default:
        break;
    }
  }

  /// Invalidates a round skip that is still waiting for our own CQ / `NO COPY`
  /// clip to finish. Esc and any newer operation event call this so the old
  /// skip can never fire after the operator changed their mind.
  void invalidatePendingAbandon() {
    _abandonToken++;
    if (_disposed || _isPaused || _pendingAbandonCount == 0) {
      return;
    }
    // Skipping cancelled the listening timeout; restore it so the round does
    // not stall waiting for input that may never come.
    final state = _retryState;
    if (state != null) {
      _setupRetryTimer(state, _retryEvent);
    }
  }

  /// F1 (`cq`) / F8 (`noCopy`) in a live round: drop the round without logging
  /// it, then start a fresh question. The abandoned station goes back into the
  /// pool and, in pile-up mode, stays audible as an interferer — except in
  /// `WaitingSubmitCall`, where the whole batch is replaced. The operator's
  /// input is left untouched — F12 is the explicit "clear input" key.
  Future<void> abandonRound({AbandonReason reason = AbandonReason.cq}) async {
    if (_disposed) return;
    final token = ++_abandonToken;
    _pendingAbandonCount++;
    // The round is changing: a prepared next question for the abandoned round
    // must not survive into the new one.
    _cancelPreparedAudio();

    try {
      final abandonedState = _stateMachine.currentState;
      _retryTimer?.cancel();
      _retryTimer = null;

      // Let the CQ / NO COPY the operator just sent finish before announcing
      // the new question. A newer key or Esc invalidates this skip and the
      // newest intent wins.
      await _waitAudioNotPlaying();
      if (_disposed ||
          token != _abandonToken ||
          !identical(_stateMachine.currentState, abandonedState)) {
        return;
      }

      final requeuedCallsign = _abandonedCallsign(abandonedState);
      final replacePileup = abandonedState is WaitingSubmitCall;
      log.info(
        'round abandoned',
        tag: 'contest.state',
        fields: <String, Object?>{
          'runId': _contestRunId,
          'reason': reason.name,
          'from': '${abandonedState.runtimeType}',
          'requeuedCallsign': requeuedCallsign,
          'replacePileup': replacePileup,
        },
      );

      final contestAnswer = await _generateNextAnswer(
        requeueCallsign: requeuedCallsign,
        replacePileup: replacePileup,
      );
      if (contestAnswer == null || _disposed || token != _abandonToken) return;

      final pileupAccents = resolvePileupAccentMap(
        contestAnswer.pileupCallsigns,
        accentPolicy: _accentPolicy,
        dxccManager: _dxccManager,
      );
      final SingleCallRunEvent event = reason == AbandonReason.noCopy
          ? NoCopy(
              nextCallAnswer: contestAnswer.callSign,
              nextExchangeAnswer: contestAnswer.exchange,
              pileupCallsigns: contestAnswer.pileupCallsigns,
              pileupExchanges: contestAnswer.pileupExchanges,
              pileupAccents: pileupAccents,
            )
          : AbandonQso(
              nextCallAnswer: contestAnswer.callSign,
              nextExchangeAnswer: contestAnswer.exchange,
              pileupCallsigns: contestAnswer.pileupCallsigns,
              pileupExchanges: contestAnswer.pileupExchanges,
              pileupAccents: pileupAccents,
            );

      _stateMachine.transition(event);
    } finally {
      _pendingAbandonCount--;
    }
  }

  /// The station currently being worked or heard, or null outside a question.
  String? _abandonedCallsign(SingleCallRunState state) => switch (state) {
    WaitingSubmitCall s => s.currentCallAnswer,
    HeRepeatCorrectCallAnswer s => s.currentCallAnswer,
    HeAskForExchange s => s.currentCallAnswer,
    WaitingSubmitMyExchange s => s.currentCallAnswer,
    ReportMyExchange s => s.currentCallAnswer,
    SpListeningCq s => s.currentCallAnswer,
    SpWaitingHisExchange s => s.currentCallAnswer,
    _ => null,
  };

  Future<void> _playAudioByStateChange(
    SingleCallRunState toState,
    SingleCallRunEvent? event,
  ) async {
    switch (toState) {
      case WaitingSubmitCall():
        final dxccId = _dxccManager.findCallsignDxccId(
          toState.currentCallAnswer,
        );
        await _playAudioByPlayType(
          toState.audioPlayType,
          dxccId,
          isResetAudioStream:
              event is SubmitCallAndHisExchange && event.isOperateInput,
          pileupAccents: toState.pileupAccents,
        );
        break;
      case WaitingSubmitMyExchange():
        final dxccId = _dxccManager.findCallsignDxccId(
          toState.currentCallAnswer,
        );
        await _playAudioByPlayType(
          toState.audioPlayType,
          dxccId,
          isResetAudioStream: event is SubmitCallAndHisExchange,
          accentDirOverride: toState.accentDir,
        );
        break;
      case QsoEnd():
        // When the operator fixed the callsign while copying the exchange, read
        // the corrected call before signing off so both sides agree on it.
        final correctedCall = toState.correctedCall;
        final loadWatch = Stopwatch()..start();
        final list = await Future.wait(<Future<Uint8List>>[
          if (correctedCall != null)
            _audioLoader.loadAudio(
              myAudioAccentDir,
              CallsignPayload(
                callsign: correctedCall,
                phonicType: _appSettings.phonicType,
              ),
            ),
          _audioLoader.loadAudio(
            myAudioAccentDir,
            CommonPayload(fileName: 'TU_QRZ.mp3'),
          ),
        ]);
        final pcmData = await concatUint8List(list);
        _audioPlayer.addAudioData(
          pcmData,
          isResetCurrentStream: true,
          isMyAudio: true,
          loadMs: loadWatch.elapsedMilliseconds,
        );
        break;
      case ReportMyExchange():
        final dxccId = _dxccManager.findCallsignDxccId(
          toState.currentCallAnswer,
        );
        await _playAudioByPlayType(
          toState.audioPlayType,
          dxccId,
          isResetAudioStream: true,
          accentDirOverride: toState.accentDir,
        );
        break;
      case HeAskForExchange():
        final dxccId = _dxccManager.findCallsignDxccId(
          toState.currentCallAnswer,
        );
        final accent =
            toState.accentDir ??
            _accentPolicy.resolve(isMe: false, dxccId: dxccId);
        final loadWatch = Stopwatch()..start();
        final list = await Future.wait(<Future<Uint8List>>[
          if (toState.isPlayMyCall)
            _audioLoader.loadAudio(
              accent,
              CallsignPayload(
                callsign: _stationCallsign,
                phonicType: _appSettings.phonicType,
              ),
            ),
          _audioLoader.loadAudio(accent, CommonPayload(fileName: 'NR.mp3')),
        ]);

        final pcmData = await concatUint8List(list);
        // Replace whatever is playing so "press once = hear once": queuing
        // would let a retry stack another clip behind the operator's CQ.
        _audioPlayer.addAudioData(
          pcmData,
          isResetCurrentStream: true,
          loadMs: loadWatch.elapsedMilliseconds,
        );
        break;
      case HeRepeatCorrectCallAnswer():
        final dxccId = _dxccManager.findCallsignDxccId(
          toState.currentCallAnswer,
        );

        final loadWatch = Stopwatch()..start();
        final pcmData = await _audioLoader.loadAudio(
          toState.accentDir ??
              _accentPolicy.resolve(isMe: false, dxccId: dxccId),
          CallsignPayload(
            callsign: toState.currentCallAnswer,
            phonicType: _appSettings.phonicType,
          ),
        );

        _audioPlayer.addAudioData(
          pcmData,
          loadMs: loadWatch.elapsedMilliseconds,
        );
        break;
      case SpListeningCq():
        // A runner calling CQ; pressing Enter pounces with our callsign. On a
        // Retry (the operator pressed AGN/CQ for a repeat) our own clip is
        // already playing, so the runner's CQ is queued behind it instead of
        // resetting the stream — otherwise the AGN is cut off unheard. Entering
        // the state fresh replaces whatever came before.
        await _playAudioByPlayType(
          PlaySearchAndPounce(call: toState.currentCallAnswer),
          _dxccManager.findCallsignDxccId(toState.currentCallAnswer),
          isResetAudioStream: event is! Retry,
        );
        break;
      case SpWaitingHisExchange():
        final dxccId = _dxccManager.findCallsignDxccId(
          toState.currentCallAnswer,
        );
        // On the initial pounce, send our callsign before the runner answers;
        // on Retry the callsign has already been sent, so replay only the answer.
        if (event is SpPounce) {
          final loadWatch = Stopwatch()..start();
          final myCallPcmData = await _audioLoader.loadAudio(
            myAudioAccentDir,
            CallsignPayload(
              callsign: _stationCallsign,
              phonicType: _appSettings.phonicType,
            ),
          );
          _audioPlayer.addAudioData(
            myCallPcmData,
            isResetCurrentStream: true,
            isMyAudio: true,
            loadMs: loadWatch.elapsedMilliseconds,
          );
        }
        // The runner answers with our call + his exchange.
        await _playAudioByPlayType(
          PlayCallExchange(
            call: _stationCallsign,
            exchange: toState.currentExchangeAnswer,
            isMe: false,
          ),
          dxccId,
        );
        break;
      case SpQsoEnd():
        final dxccId = _dxccManager.findCallsignDxccId(
          toState.currentCallAnswer,
        );
        // Step 4: we send "Roger + our serial", interrupting whatever is still
        // playing since the operator sent it with Enter.
        await _playAudioByPlayType(
          PlayExchange(exchange: toState.myExchange, isMe: true),
          dxccId,
          isResetAudioStream: true,
        );
        // Step 5: he signs off with TU. No received-TU clip exists, so the
        // operator's own TU clip is reused as a received signal.
        final loadWatch = Stopwatch()..start();
        final tuPcmData = await _audioLoader.loadAudio(
          myAudioAccentDir,
          CommonPayload(fileName: 'TU_QRZ.mp3'),
        );
        _audioPlayer.addAudioData(
          tuPcmData,
          loadMs: loadWatch.elapsedMilliseconds,
        );
        break;
    }
  }

  Future<void> _playAudioByPlayType(
    AudioPlayType playType,
    int dxccId, {
    bool isResetAudioStream = false,
    String? accentDirOverride,
    Map<String, String> pileupAccents = const {},
  }) async {
    String resolveAssetDir({required bool isMe}) {
      if (!isMe && accentDirOverride != null) {
        return accentDirOverride;
      }
      return _accentPolicy.resolve(isMe: isMe, dxccId: dxccId);
    }

    // The next question may already be fully synthesised from the previous
    // sign-off window. A matching key consumes it; otherwise fall through to
    // the normal load/mix path.
    final preparedKey = _preparedKeyForPlayType(
      playType,
      pileupAccents,
      accentDirOverride,
    );
    if (preparedKey != null) {
      final task = _preparedAudioTask;
      if (task != null && task.key == preparedKey) {
        _preparedAudioTask = null;
        final ready = await task.ready;
        if (_disposed) {
          return;
        }
        if (ready && _audioPlayer.addPreparedAudio(preparedKey)) {
          return;
        }
        // A failed preparation falls back to the normal path; make sure the
        // half-filled slot cannot be consumed later.
        _audioPlayer.clearPreparedAudio(preparedKey);
      }
    }

    final loadWatch = Stopwatch()..start();
    switch (playType) {
      case NoPlay():
        // play nothing
        break;
      case PlayExchange():
        final assetDir = resolveAssetDir(isMe: playType.isMe);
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

        _audioPlayer.addAudioData(
          pcmData,
          isResetCurrentStream: isResetAudioStream,
          isMyAudio: playType.isMe,
          loadMs: loadWatch.elapsedMilliseconds,
        );
        break;
      case PlayCallExchange():
        final assetDir = resolveAssetDir(isMe: playType.isMe);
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

        _audioPlayer.addAudioData(
          pcmData,
          isResetCurrentStream: isResetAudioStream,
          isMyAudio: playType.isMe,
          loadMs: loadWatch.elapsedMilliseconds,
        );
        break;
      case PlayCall():
        final pcmData = await _audioLoader.loadAudio(
          resolveAssetDir(isMe: playType.isMe),
          CallsignPayload(
            callsign: playType.callToPlay,
            phonicType: _appSettings.phonicType,
          ),
        );
        _audioPlayer.addAudioData(
          pcmData,
          isResetCurrentStream: isResetAudioStream,
          isMyAudio: playType.isMe,
          loadMs: loadWatch.elapsedMilliseconds,
        );
        break;
      case PlayPileup():
        // Every caller resolves its own DXCC and accent. In `auto` accent mode a
        // deterministic rotation avoids two stations sharing a voice, which
        // would otherwise collapse the pile-up into one timbre. When a subset
        // is replayed after an ambiguous partial, reuse the round's locked
        // accents so no caller suddenly changes voice.
        final fallbackAccents = _resolvePileupAccents(playType.calls);
        final accentDirs = [
          for (var index = 0; index < playType.calls.length; index++)
            pileupAccents[playType.calls[index]] ?? fallbackAccents[index],
        ];
        final pcm = await _composePileupPcm(playType.calls, accentDirs);
        if (pcm == null) {
          break;
        }

        _audioPlayer.addAudioData(
          pcm,
          isResetCurrentStream: isResetAudioStream,
          isLevelNormalized: true,
          // QSB was already applied per station; the player must not fade the
          // whole mix a second time.
          isQsbApplied: true,
          loadMs: loadWatch.elapsedMilliseconds,
        );
        break;
      case PlaySearchAndPounce():
        final assetDir = _accentPolicy.resolve(isMe: false, dxccId: dxccId);
        final pieces = await Future.wait(<Future<Uint8List>>[
          _audioLoader.loadAudio(
            myAudioAccentDir,
            CommonPayload(fileName: 'CQ.mp3'),
          ),
          _audioLoader.loadAudio(
            assetDir,
            CallsignPayload(
              callsign: playType.call,
              phonicType: _appSettings.phonicType,
            ),
          ),
        ]);
        _audioPlayer.addAudioData(
          await concatUint8List(pieces),
          isResetCurrentStream: isResetAudioStream,
          loadMs: loadWatch.elapsedMilliseconds,
        );
        break;
    }
  }

  /// Builds the exact PCM a pile-up will play, without queueing it.
  ///
  /// Shared by live playback and the next-question pre-synthesis so both paths
  /// always produce identical bytes.
  Future<Uint8List?> _composePileupPcm(
    List<String> calls,
    List<String> accentDirs,
  ) async {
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

    final difficulty = _appSettings.difficulty;
    final headroom = difficulty.pileupHeadroom;
    log.debug(
      'pile-up mix',
      tag: 'audio.pileup',
      fields: {
        'stations': pieces.length,
        'accents': accentDirs.join(','),
        'gains': difficulty.pileupInterfererGains.join(','),
        'headroom': difficulty.pileupHeadroom,
        'staggerMs': difficulty.pileupStaggerSamples / 24,
        'frequencyOffsetHz': difficulty.pileupFrequencyOffsetHz,
      },
    );

    Uint8List stationPcm(
      List<Uint8List> parts, {
      required int hash,
      required double rate,
      required int shiftHz,
      required double timbreDb,
      required double qsbDepth,
      required double qsbPhase,
      required double targetRms,
    }) {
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

    final targetHash = _pileupHash(calls.first);
    final targetPcm = stationPcm(
      pieces.first,
      hash: targetHash,
      rate: 1.0,
      shiftHz: 0,
      timbreDb: 0,
      qsbDepth: difficulty.qsbDepth * 0.5,
      qsbPhase: 0,
      targetRms: referenceSpeechRms * headroom,
    );

    if (pieces.length <= 1) {
      return targetPcm;
    }

    final interferers = <PileupInterferer>[];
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
      final pcm = stationPcm(
        pieces[index],
        hash: hash,
        rate: rate,
        shiftHz: shift,
        timbreDb: timbre,
        qsbDepth: difficulty.qsbDepth,
        qsbPhase: qsbPhase,
        targetRms: referenceSpeechRms * gain * headroom,
      );
      interferers.add(
        PileupInterferer(
          pcm: pcm,
          gain: 1.0,
          // Near-simultaneous callers: every station enters within a few
          // hundred milliseconds, so the result is a pile-up rather than a
          // queue of single voices.
          offsetSamples: difficulty.pileupStaggerSamples * index + hash % 601,
        ),
      );
    }

    return mixPileup(targetPcm, interferers);
  }

  String _accentForCall(String callsign) => _accentPolicy.resolve(
    isMe: false,
    dxccId: _dxccManager.findCallsignDxccId(callsign),
  );

  List<String> _pileupAccentDirs(
    List<String> calls,
    Map<String, String> accents,
  ) {
    final fallback = _resolvePileupAccents(calls);
    return <String>[
      for (var index = 0; index < calls.length; index++)
        accents[calls[index]] ?? fallback[index],
    ];
  }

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

  List<String> _resolvePileupAccents(List<String> callsigns) {
    final map = resolvePileupAccentMap(
      callsigns,
      accentPolicy: _accentPolicy,
      dxccManager: _dxccManager,
    );
    return [for (final callsign in callsigns) map[callsign]!];
  }

  void _setupRetryTimer(SingleCallRunState toState, SingleCallRunEvent? event) {
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryState = null;
    _retryEvent = null;

    if (_isPaused) {
      return;
    }

    switch (toState) {
      case WaitingSubmitCall():
      case SpListeningCq():
      case SpWaitingHisExchange():
        _armRetryTimer(toState, event);
        break;
      case WaitingSubmitMyExchange():
      case HeAskForExchange():
      case HeRepeatCorrectCallAnswer():
        // An in-flight QSO is replayed automatically once after the first
        // silence. A Retry that already replayed must not arm the timer again,
        // or the round would repeat itself every 10 s forever.
        if (event is! Retry) {
          _armRetryTimer(toState, event);
        }
        break;
      case QsoEnd():
      case ReportMyExchange():
      case SpQsoEnd():
        break;
    }
  }

  void _armRetryTimer(SingleCallRunState toState, SingleCallRunEvent? event) {
    _retryState = toState;
    _retryEvent = event;
    _retryTimer = Timer(_retryTimeout, () {
      _stateMachine.transition(Retry());
    });
  }

  /// Restarts the listening timeout for the current state. Typing must not
  /// be interrupted by an automatic re-send, and a round skip in progress
  /// must not have its timer re-armed behind its back by an input edit.
  void _resetRetryTimer() {
    if (_disposed || _pendingAbandonCount > 0) return;
    _setupRetryTimer(_stateMachine.currentState, null);
  }

  Future<void> _handleReportMyExchange(ReportMyExchange toState) async {
    log.debug('_handleReportMyExchange!', tag: 'contest');
    await _waitAudioNotPlaying();

    final currentState = _stateMachine.currentState;
    log.debug('currentState: $currentState', tag: 'contest');
    if (_disposed || !identical(_stateMachine.currentState, toState)) {
      return;
    }

    await Future.delayed(Duration(milliseconds: 500));
    await _waitUntilResumed();
    if (_disposed || !identical(_stateMachine.currentState, toState)) return;

    // A contest simulator is unforgiving: every non-empty submission is a
    // logged copy. A wrong callsign is not rejected here; it flows through the
    // QSO and is scored as a busted call, just like a real log check.
    _stateMachine.transition(ReceiveExchange());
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

  /// Commits the QSO and rolls into the next one. Run mode (`QsoEnd`) and S&P
  /// (`SpQsoEnd`) share this; only the sign-off audio differs.
  ///
  /// Committing is best effort, advancing is not: an empty copy, a failed
  /// insert or a scoring error must never leave the machine parked in the
  /// sign-off state, which handles nothing but `NextCall` and arms no retry
  /// timer.
  Future<void> _logQsoAndAdvance({
    required String correctCall,
    required String correctExchange,
    required String submitCall,
    required String submitExchange,
    String? accentDirOverride,
  }) async {
    if (submitCall.isEmpty || submitExchange.isEmpty) {
      log.warn(
        'QSO skipped: his call or exchange is empty',
        tag: 'contest.state',
        fields: <String, Object?>{
          'call': submitCall,
          'exchange': submitExchange,
        },
      );
    } else {
      try {
        final accentDir =
            accentDirOverride ??
            _accentPolicy.resolve(
              isMe: false,
              dxccId: _dxccManager.findCallsignDxccId(correctCall),
            );
        final phonicType = _appSettings.phonicType;
        final callPhonicDirs = _audioLoader.resolvePhonicDirs(
          accentDir,
          correctCall,
          phonicType,
        );
        final exchangePhonicDirs = _audioLoader.resolvePhonicDirs(
          accentDir,
          _contestType.formatExchangeForAudio(correctExchange),
          phonicType,
        );

        final submitQso = await _appDatabase.qsoTable.insertReturningOrNull(
          QsoTableCompanion.insert(
            utcInSeconds: _contestTimer.elapseTime.inSeconds,
            runId: _contestRunId,
            stationCallsign: _stationCallsign,
            callsign: submitCall,
            callsignCorrect: correctCall,
            exchange: _contestType.exchangeManager.processExchange(
              submitExchange,
            ),
            exchangeCorrect: correctExchange,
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
              'call': submitCall,
              'exchange': submitQso.exchange,
              'correctCall': correctCall,
              'correctExchange': correctExchange,
              'duplicate': duplicate,
            },
          );
          _scoreManager.addQso(latestQsos, submitQso);
        }
      } catch (error, stackTrace) {
        log.error(
          'failed to log the QSO, advancing anyway',
          tag: 'contest.state',
          fields: <String, Object?>{'call': submitCall},
          error: error,
          stackTrace: stackTrace,
        );
      }
    }

    if (_disposed) return;
    _inputHandler.clear();
    final contestAnswer = await _generateNextAnswer(
      workedCallsign: correctCall,
    );
    if (contestAnswer == null) return;

    final nextPileupAccents = resolvePileupAccentMap(
      contestAnswer.pileupCallsigns,
      accentPolicy: _accentPolicy,
      dxccManager: _dxccManager,
    );
    // Use the TU_QRZ window to fetch and decode the next question's clips, so
    // the transition starts from the shared cache instead of the network.
    unawaited(
      _prefetchAnswerAudio(contestAnswer, pileupAccents: nextPileupAccents),
    );

    await _waitAudioNotPlaying();
    if (_disposed) return;
    _stateMachine.transition(
      NextCall(
        callAnswer: contestAnswer.callSign,
        exchangeAnswer: contestAnswer.exchange,
        pileupCallsigns: contestAnswer.pileupCallsigns,
        pileupExchanges: contestAnswer.pileupExchanges,
        pileupAccents: nextPileupAccents,
      ),
    );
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
    _cancelPreparedAudio();
    final key = _preparedKeyForAnswer(answer, pileupAccents);
    final task = _PreparedAudioTask(key);
    _preparedAudioTask = task;

    try {
      final phonicType = _appSettings.phonicType;
      var prepared = false;
      if (answer.isSearchAndPounce) {
        final accent = _accentForCall(answer.callSign);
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
        final pcm = await _composePileupPcm(answer.pileupCallsigns, accents);
        prepared =
            pcm != null &&
            _audioPlayer.prepareNextAudio(
              pcm,
              key: key,
              isLevelNormalized: true,
              isQsbApplied: true,
            );
      } else {
        final accent = _accentForCall(answer.callSign);
        final pcm = await _audioLoader.loadAudio(
          accent,
          CallsignPayload(callsign: answer.callSign, phonicType: phonicType),
        );
        prepared = _audioPlayer.prepareNextAudio(pcm, key: key);
      }
      task.complete(prepared);
    } catch (error, stackTrace) {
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
      // A new question gets a fresh phonic-lock round; the audio prefetch below
      // resolves and locks its letters while the previous sign-off finishes.
      _roundGeneration++;
      _audioLoader.beginRound();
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
  _PreparedAudioTask(this.key);

  final String key;
  final Completer<bool> _ready = Completer<bool>();

  Future<bool> get ready => _ready.future;

  void complete(bool prepared) {
    if (!_ready.isCompleted) {
      _ready.complete(prepared);
    }
  }
}

/// Resolves one accent directory per pile-up member.
///
/// In `auto` accent mode two callers are never allowed to share a voice: a
/// deterministic rotation keeps every station timbrally distinct. A pinned
/// accent is the operator's explicit choice and is left untouched.
Map<String, String> resolvePileupAccentMap(
  List<String> callsigns, {
  required AccentPolicy accentPolicy,
  required DxccManager dxccManager,
}) {
  final resolved = <String, String>{};
  final used = <String>{};
  final pinned = accentPolicy.accent.assetDir;
  for (final callsign in callsigns) {
    final dxccId = dxccManager.findCallsignDxccId(callsign);
    var accent = accentPolicy.resolve(isMe: false, dxccId: dxccId);
    if (pinned == null && used.contains(accent)) {
      accent = _nextUnusedPileupAccent(accent, used);
    }
    used.add(accent);
    resolved[callsign] = accent;
  }
  return resolved;
}

String _nextUnusedPileupAccent(String current, Set<String> used) {
  const rotation = <String>['US', 'UK', 'JP', 'RU', 'IN'];
  final start = max(0, rotation.indexOf(current));
  for (var step = 1; step <= rotation.length; step++) {
    final candidate = rotation[(start + step) % rotation.length];
    if (!used.contains(candidate)) return candidate;
  }
  return current;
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
