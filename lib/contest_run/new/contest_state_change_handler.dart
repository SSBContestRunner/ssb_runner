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
  bool _isAbandoning = false;
  Completer<void>? _resumeCompleter;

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

  /// F1 in the middle of a QSO: drop the round without logging it, then start
  /// a fresh question. The abandoned station goes back into the pool and, in
  /// pile-up mode, stays audible as an interferer. The operator's input is left
  /// untouched — F12 is the explicit "clear input" key.
  Future<void> abandonRound() async {
    if (_disposed || _isAbandoning) return;
    _isAbandoning = true;

    try {
      final abandonedState = _stateMachine.currentState;
      _retryTimer?.cancel();
      _retryTimer = null;

      // Let the CQ the operator just sent finish before announcing the new
      // pile-up. If the round moved on meanwhile, the newer state wins.
      await _waitAudioNotPlaying();
      if (_disposed || !identical(_stateMachine.currentState, abandonedState)) {
        return;
      }

      final requeuedCallsign = _abandonedCallsign(abandonedState);
      log.info(
        'round abandoned',
        tag: 'contest.state',
        fields: <String, Object?>{
          'runId': _contestRunId,
          'reason': 'cq',
          'from': '${abandonedState.runtimeType}',
          'requeuedCallsign': requeuedCallsign,
        },
      );

      final contestAnswer = await _generateNextAnswer(
        requeueCallsign: requeuedCallsign,
      );
      if (contestAnswer == null || _disposed) return;

      _stateMachine.transition(
        AbandonQso(
          nextCallAnswer: contestAnswer.callSign,
          nextExchangeAnswer: contestAnswer.exchange,
          pileupCallsigns: contestAnswer.pileupCallsigns,
          pileupExchanges: contestAnswer.pileupExchanges,
          pileupAccents: resolvePileupAccentMap(
            contestAnswer.pileupCallsigns,
            accentPolicy: _accentPolicy,
            dxccManager: _dxccManager,
          ),
        ),
      );
    } finally {
      _isAbandoning = false;
    }
  }

  /// The station being worked on in an in-flight QSO, or null outside one.
  String? _abandonedCallsign(SingleCallRunState state) => switch (state) {
    HeRepeatCorrectCallAnswer s => s.currentCallAnswer,
    HeAskForExchange s => s.currentCallAnswer,
    WaitingSubmitMyExchange s => s.currentCallAnswer,
    ReportMyExchange s => s.currentCallAnswer,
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
        final list = [
          if (correctedCall != null)
            await _audioLoader.loadAudio(
              myAudioAccentDir,
              CallsignPayload(
                callsign: correctedCall,
                phonicType: _appSettings.phonicType,
              ),
            ),
          await _audioLoader.loadAudio(
            myAudioAccentDir,
            CommonPayload(fileName: 'TU_QRZ.mp3'),
          ),
        ];
        final pcmData = await concatUint8List(list);
        _audioPlayer.addAudioData(
          pcmData,
          isResetCurrentStream: true,
          isMyAudio: true,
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
        final list = [
          if (toState.isPlayMyCall)
            await _audioLoader.loadAudio(
              accent,
              CallsignPayload(
                callsign: _stationCallsign,
                phonicType: _appSettings.phonicType,
              ),
            ),
          await _audioLoader.loadAudio(
            accent,
            CommonPayload(fileName: 'NR.mp3'),
          ),
        ];

        final pcmData = await concatUint8List(list);
        // Replace whatever is playing so "press once = hear once": queuing
        // would let a retry stack another clip behind the operator's CQ.
        _audioPlayer.addAudioData(pcmData, isResetCurrentStream: true);
        break;
      case HeRepeatCorrectCallAnswer():
        final dxccId = _dxccManager.findCallsignDxccId(
          toState.currentCallAnswer,
        );

        final pcmData = await _audioLoader.loadAudio(
          toState.accentDir ??
              _accentPolicy.resolve(isMe: false, dxccId: dxccId),
          CallsignPayload(
            callsign: toState.currentCallAnswer,
            phonicType: _appSettings.phonicType,
          ),
        );

        _audioPlayer.addAudioData(pcmData);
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
        final tuPcmData = await _audioLoader.loadAudio(
          myAudioAccentDir,
          CommonPayload(fileName: 'TU_QRZ.mp3'),
        );
        _audioPlayer.addAudioData(tuPcmData);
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

    switch (playType) {
      case NoPlay():
        // play nothing
        break;
      case PlayExchange():
        final assetDir = resolveAssetDir(isMe: playType.isMe);
        final rstAudioFileName = obtainRstAudioFileName(playType.isMe);

        final rstPcmData = await _audioLoader.loadAudio(
          assetDir,
          CommonPayload(fileName: rstAudioFileName),
        );

        final exchangePcmData = await _audioLoader.loadAudio(
          assetDir,
          CallsignPayload(
            callsign: _contestType.formatExchangeForAudio(
              playType.exchangeToPlay,
            ),
            phonicType: _appSettings.phonicType,
          ),
        );

        final pcmData = await concatUint8List([rstPcmData, exchangePcmData]);

        _audioPlayer.addAudioData(
          pcmData,
          isResetCurrentStream: isResetAudioStream,
          isMyAudio: playType.isMe,
        );
        break;
      case PlayCallExchange():
        final assetDir = resolveAssetDir(isMe: playType.isMe);
        final callSignPcmData = await _audioLoader.loadAudio(
          assetDir,
          CallsignPayload(
            callsign: playType.call,
            phonicType: _appSettings.phonicType,
          ),
        );

        final rstPcmData = await _audioLoader.loadAudio(
          assetDir,
          CommonPayload(
            fileName: obtainRstAudioFileName(
              playType.isMe,
              isCallsignCorrect: false,
            ),
          ),
        );

        final exchangePcmData = await _audioLoader.loadAudio(
          assetDir,
          CallsignPayload(
            callsign: _contestType.formatExchangeForAudio(
              playType.exchangeToPlay,
            ),
            phonicType: _appSettings.phonicType,
          ),
        );

        final pcmData = await concatUint8List([
          callSignPcmData,
          rstPcmData,
          exchangePcmData,
        ]);

        _audioPlayer.addAudioData(
          pcmData,
          isResetCurrentStream: isResetAudioStream,
          isMyAudio: playType.isMe,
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
        final pieces = await Future.wait([
          for (var index = 0; index < playType.calls.length; index++)
            _audioLoader.loadCallsignPieces(
              accentDirs[index],
              CallsignPayload(
                callsign: playType.calls[index],
                phonicType: _appSettings.phonicType,
              ),
            ),
        ]);
        if (pieces.every((parts) => parts.every((part) => part.isEmpty))) {
          break;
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
          return normalizeSpeechPcm(
            pcm,
            targetRms: targetRms,
            peakCeiling: 0.95,
          );
        }

        final targetHash = _pileupHash(playType.calls.first);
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
          _audioPlayer.addAudioData(
            targetPcm,
            isResetCurrentStream: isResetAudioStream,
            isLevelNormalized: true,
            isQsbApplied: true,
          );
          break;
        }

        final interferers = <PileupInterferer>[];
        for (var index = 1; index < pieces.length; index++) {
          final callsign = playType.calls[index];
          final hash = _pileupHash(callsign);
          final gain =
              difficulty.pileupInterfererGains[(index - 1).clamp(
                0,
                difficulty.pileupInterfererGains.length - 1,
              )];
          final rate =
              1 + _pileupRateJitter(hash, difficulty.pileupSpeedSpread);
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
              offsetSamples:
                  difficulty.pileupStaggerSamples * index + hash % 601,
            ),
          );
        }

        _audioPlayer.addAudioData(
          mixPileup(targetPcm, interferers),
          isResetCurrentStream: isResetAudioStream,
          isLevelNormalized: true,
          // QSB was already applied per station; the player must not fade the
          // whole mix a second time.
          isQsbApplied: true,
        );
        break;
      case PlaySearchAndPounce():
        final assetDir = _accentPolicy.resolve(isMe: false, dxccId: dxccId);
        final cq = await _audioLoader.loadAudio(
          myAudioAccentDir,
          CommonPayload(fileName: 'CQ.mp3'),
        );
        final call = await _audioLoader.loadAudio(
          assetDir,
          CallsignPayload(
            callsign: playType.call,
            phonicType: _appSettings.phonicType,
          ),
        );
        _audioPlayer.addAudioData(
          await concatUint8List([cq, call]),
          isResetCurrentStream: isResetAudioStream,
        );
        break;
    }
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

  /// Restarts the listening timeout for the current state. Typing must not be
  /// interrupted by an automatic re-send.
  void _resetRetryTimer() {
    if (_disposed) return;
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
    await _waitAudioNotPlaying();
    if (_disposed) return;
    _stateMachine.transition(
      NextCall(
        callAnswer: contestAnswer.callSign,
        exchangeAnswer: contestAnswer.exchange,
        pileupCallsigns: contestAnswer.pileupCallsigns,
        pileupExchanges: contestAnswer.pileupExchanges,
        pileupAccents: resolvePileupAccentMap(
          contestAnswer.pileupCallsigns,
          accentPolicy: _accentPolicy,
          dxccManager: _dxccManager,
        ),
      ),
    );
  }

  /// Produces the next question, or `null` once the answer sequence is
  /// exhausted (in which case the run is finished and the review is shown).
  /// [requeueCallsign] is passed only from the abandon path; [workedCallsign]
  /// is passed after completing a QSO so pile-up mode consumes the worked
  /// caller and retains unworked callers for the next round.
  Future<ContestAnswer?> _generateNextAnswer({
    String? requeueCallsign,
    String? workedCallsign,
  }) async {
    try {
      return _answerGenerator.generateAnswer(
        requeueCallsign: requeueCallsign,
        workedCallsign: workedCallsign,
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
