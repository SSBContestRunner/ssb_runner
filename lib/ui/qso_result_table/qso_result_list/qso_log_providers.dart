import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/qso_voice_replay_service.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/db/app_database.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/audio/audio_bootstrap.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_result.dart';

/// QSO rows of the current run, mapped through [qsoResultsFromRecords] with the
/// replay availability of the current session phase applied.
final qsoRecordListProvider =
    NotifierProvider<QsoRecordListNotifier, List<QsoResult>>(
      QsoRecordListNotifier.new,
    );

class QsoRecordListNotifier extends Notifier<List<QsoResult>> {
  @override
  List<QsoResult> build() {
    final runId = ref.watch(currentRunIdProvider);
    final database = ref.watch(appDatabaseProvider);

    var records = const <QsoTableData>[];
    var sessionIdle =
        ref.read(sessionPhaseProvider) == ContestSessionPhase.idle;

    ref.listen(sessionPhaseProvider, (previous, phase) {
      final idle = phase == ContestSessionPhase.idle;
      if (idle == sessionIdle) {
        return;
      }
      sessionIdle = idle;
      if (ref.mounted) {
        state = qsoResultsFromRecords(records, sessionIdle: sessionIdle);
      }
    });

    if (runId.isEmpty) {
      return const [];
    }

    final stream = database.watchQsosForRun(runId);
    final subscription = stream.listen((rows) {
      records = rows;
      if (ref.mounted) {
        state = qsoResultsFromRecords(rows, sessionIdle: sessionIdle);
      }
    });
    ref.onDispose(() => unawaited(subscription.cancel()));
    return const [];
  }
}

/// Rows that carry a correction, for the corrections drawer.
final qsoCorrectionsProvider = Provider<List<QsoResult>>((ref) {
  return ref
      .watch(qsoRecordListProvider)
      .where((qso) => qso.hasCorrection)
      .toList();
});

enum QsoVoiceReplayNoticeKind { interrupted, stopped }

class QsoVoiceReplayNotice {
  const new({
    required this.seq,
    required this.kind,
    required this.fromCall,
    required this.toCall,
  });

  final int seq;
  final QsoVoiceReplayNoticeKind kind;
  final String fromCall;
  final String toCall;
}

class QsoVoiceReplayState {
  const new({this.playingId, this.notice});

  /// Id of the row currently playing. Only one row can hold it (last wins).
  final int? playingId;

  final QsoVoiceReplayNotice? notice;
}

/// Replay service bound to the run manager's audio devices and settings.
final qsoVoiceReplayServiceProvider = Provider<QsoVoiceReplayService>((ref) {
  final manager = ref.watch(contestManagerProvider);
  return QsoVoiceReplayService(
    audioLoader: manager.audioLoader,
    audioPlayer: manager.audioPlayer,
    appSettings: manager.appSettings,
  );
});

/// One-row voice replay for the QSO log, replacing `QsoVoiceReplayCubit`.
final qsoVoiceReplayProvider =
    NotifierProvider<QsoVoiceReplayNotifier, QsoVoiceReplayState>(
      QsoVoiceReplayNotifier.new,
    );

class QsoVoiceReplayNotifier extends Notifier<QsoVoiceReplayState> {
  QsoVoiceReplayService? _service;
  var _sessionIdle = true;
  var _token = 0;
  var _noticeSeq = 0;
  QsoResult? _current;

  @override
  QsoVoiceReplayState build() {
    _service = ref.watch(qsoVoiceReplayServiceProvider);
    _sessionIdle = ref.read(sessionPhaseProvider) == ContestSessionPhase.idle;

    ref.listen(sessionPhaseProvider, (previous, phase) => _onPhase(phase));
    ref.onDispose(() {
      _token++;
      // `_sessionIdle` already mirrors the phase; reading a provider inside
      // `onDispose` is forbidden by Riverpod 3.
      if (_sessionIdle) {
        _service?.finish();
      }
    });
    return const QsoVoiceReplayState();
  }

  void _onPhase(ContestSessionPhase phase) {
    final idle = phase == ContestSessionPhase.idle;
    if (_sessionIdle && idle) {
      return;
    }
    _sessionIdle = idle;
    if (idle || _current == null) {
      return;
    }

    // A training run took the player over: drop the replay UI state without
    // touching the contest audio.
    _token++;
    _current = null;
    _service?.abandon();
    if (ref.mounted) {
      state = const QsoVoiceReplayState();
    }
  }

  void play(QsoResult row) {
    if (!row.canReplay || !_sessionIdle) {
      return;
    }

    if (state.playingId == row.id) {
      stop();
      return;
    }

    final previous = _current;
    final token = ++_token;
    _current = row;

    if (previous != null) {
      log.info(
        '✕ 打断 ${previous.correctCall}',
        tag: 'qso.replay',
        fields: <String, Object?>{
          'interrupted': previous.correctCall,
          'next': row.correctCall,
        },
      );
      _service?.interrupt();
      _noticeSeq++;
      state = QsoVoiceReplayState(
        playingId: row.id,
        notice: QsoVoiceReplayNotice(
          seq: _noticeSeq,
          kind: QsoVoiceReplayNoticeKind.interrupted,
          fromCall: previous.correctCall,
          toCall: row.correctCall,
        ),
      );
    } else {
      state = QsoVoiceReplayState(playingId: row.id);
    }

    unawaited(_run(row, token));
  }

  Future<void> _run(QsoResult row, int token) async {
    final request = _requestFor(row);
    if (request == null) {
      _skipReplay(row, token, 'replay skipped: missing replay metadata');
      return;
    }

    // On web the engine only unlocks inside a user gesture, and the very first
    // replay after a page refresh may arrive before that init finished.
    final audioReady = await ensureAudioInitialized();
    if (!ref.mounted || token != _token) {
      // A phase change during initialization invalidates the token and
      // abandons the service in `_onPhase`; nothing else may run for it.
      return;
    }
    if (!audioReady) {
      _skipReplay(row, token, 'replay skipped: audio unavailable');
      return;
    }
    await _play(row, request, token);
  }

  Future<void> _play(
    QsoResult row,
    QsoVoiceReplayRequest request,
    int token,
  ) async {
    final service = _service!;
    final pcm =
        await (service
              ..preArmNoiseBed()
              ..prepare())
            .compose(request);
    if (!ref.mounted || token != _token) {
      // The same token guard covers a phase change during composition.
      return;
    }
    if (pcm.isEmpty) {
      _skipReplay(row, token, 'replay produced no audio');
      return;
    }

    log.info(
      '▶ ${row.correctCall} ${row.serial}',
      tag: 'qso.replay',
      fields: <String, Object?>{
        'call': row.correctCall,
        'serial': row.serial,
        'accent': request.accentDir,
      },
    );
    service.play(pcm);

    // Event driven: the player resolves the wait when the queue drains, so the
    // button never lags behind a naturally finished replay.
    while (token == _token && service.isPlaying) {
      await service.waitUntilIdle();
    }
    if (!ref.mounted || token != _token) {
      return;
    }

    // Playback ended on its own: go straight back to ▶.
    _finishState(token);
  }

  void _skipReplay(QsoResult row, int token, String reason) {
    log.warn(
      reason,
      tag: 'qso.replay',
      fields: <String, Object?>{'call': row.correctCall},
    );
    _finishState(token);
  }

  void stop() {
    final current = _current;
    if (current == null) {
      return;
    }

    _token++;
    _current = null;
    log.info(
      '✕ 打断 ${current.correctCall}',
      tag: 'qso.replay',
      fields: <String, Object?>{'call': current.correctCall},
    );
    _service
      ?..interrupt()
      ..finish();
    _noticeSeq++;
    if (ref.mounted) {
      state = QsoVoiceReplayState(
        notice: QsoVoiceReplayNotice(
          seq: _noticeSeq,
          kind: QsoVoiceReplayNoticeKind.stopped,
          fromCall: current.correctCall,
          toCall: '',
        ),
      );
    }
  }

  void _finishState(int token) {
    if (token != _token || !ref.mounted) {
      return;
    }
    state = const QsoVoiceReplayState();
    _current = null;
    // A still-valid token means no non-idle phase change occurred, so the
    // replay environment belongs to this idle session and can be finished.
    _service?.finish();
  }

  QsoVoiceReplayRequest? _requestFor(QsoResult row) {
    final accentDir = row.accentDir;
    final phonicTypeId = row.phonicTypeId;
    final callDirs = row.callPhonicDirs;
    final exchangeDirs = row.exchangePhonicDirs;
    if (accentDir == null || phonicTypeId == null) {
      return null;
    }
    if (callDirs == null || exchangeDirs == null) {
      return null;
    }
    final contestType = ref.read(contestManagerProvider).contestType;
    if (contestType == null) {
      return null;
    }

    final phonicType = PhonicType.values.firstWhere(
      (type) => type.name == phonicTypeId,
      orElse: () => PhonicType.standard,
    );

    return QsoVoiceReplayRequest(
      accentDir: accentDir,
      phonicType: phonicType,
      call: QsoVoiceReplayClip(text: row.correctCall, phonicDirs: callDirs),
      exchange: QsoVoiceReplayClip(
        text: contestType.formatExchangeForAudio(row.correctExchange),
        phonicDirs: exchangeDirs,
      ),
    );
  }
}
