import 'package:flutter/foundation.dart' show immutable;
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/pcm_waveform.dart';
import 'package:ssb_runner/audio/qso_voice_replay_service.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';

/// Identity of one shared-player replay request.
@immutable
class QsoVoiceReplayKey {
  const new({
    required this.runId,
    required this.qsoId,
    required this.content,
    this.call = '',
  });

  final String runId;
  final int qsoId;
  final ReplayContent content;
  final String call;

  @override
  bool operator ==(Object other) =>
      other is QsoVoiceReplayKey &&
      (runId, qsoId, content, call) ==
          (other.runId, other.qsoId, other.content, other.call);

  @override
  int get hashCode => Object.hash(runId, qsoId, content, call);
}

/// One record to replay, independent from the live contest configuration.
class QsoVoiceReplayTarget {
  const new({
    required this.key,
    required this.row,
    this.contestId,
    this.blind = false,
  });

  final QsoVoiceReplayKey key;
  final QsoResult row;
  final String? contestId;
  final bool blind;
}

enum QsoVoiceReplayNoticeKind { interrupted, stopped, failed }

class QsoVoiceReplayCalls {
  const new({required this.fromCall, this.toCall = ''});

  final String fromCall;
  final String toCall;
}

class QsoVoiceReplayNotice {
  const new({
    required this.seq,
    required this.kind,
    required this.calls,
    this.blind = false,
  });

  final int seq;
  final QsoVoiceReplayNoticeKind kind;
  final QsoVoiceReplayCalls calls;
  final bool blind;

  String get fromCall => calls.fromCall;
  String get toCall => calls.toCall;
}

enum QsoVoiceReplayFailure {
  audioUnavailable,
  missingVoice,
  composeFailed,
  emptyAudio,
  rowMissing,
}

/// Waveform and total duration of the current clip.
class QsoVoiceReplayClipInfo {
  const new({required this.waveform});

  final PcmWaveform waveform;

  Duration get duration => waveform.duration;
}

/// Playback details shown by the fixed bottom player and blind view.
class QsoVoicePlayback {
  const new({
    this.clip,
    this.position = Duration.zero,
    this.blind = false,
    this.failure,
  });

  final QsoVoiceReplayClipInfo? clip;
  final Duration position;
  final bool blind;
  final QsoVoiceReplayFailure? failure;

  static const Object _unset = Object();

  QsoVoicePlayback copyWith({
    QsoVoiceReplayClipInfo? clip,
    Duration? position,
    bool? blind,
    Object? failure = _unset,
  }) => QsoVoicePlayback(
    clip: clip ?? this.clip,
    position: position ?? this.position,
    blind: blind ?? this.blind,
    failure: identical(failure, _unset)
        ? this.failure
        : failure as QsoVoiceReplayFailure?,
  );
}

class QsoVoiceReplayState {
  const new({this.key, this.notice, this.playback = const QsoVoicePlayback()});

  final QsoVoiceReplayKey? key;
  final QsoVoiceReplayNotice? notice;
  final QsoVoicePlayback playback;

  int? get playingId => key?.qsoId;
  bool get isShowingPlayer => playback.clip != null;
  PcmWaveform? get waveform => playback.clip?.waveform;
  Duration get position => playback.position;
  Duration get duration => playback.playbackDuration;
  QsoVoiceReplayFailure? get failure => playback.failure;
}

extension on QsoVoicePlayback {
  Duration get playbackDuration => clip?.duration ?? Duration.zero;
}

/// Builds the synthesis plan of [target] without the live contest state.
QsoVoiceReplayPlan? buildReplayPlan(
  QsoVoiceReplayTarget target, {
  ContestType? fallbackContestType,
}) {
  final row = target.row;
  final accentDir = row.accentDir;
  final phonicTypeId = row.phonicTypeId;
  if (accentDir == null || phonicTypeId == null) return null;
  final content = target.key.content;
  final call = _callClip(row, content);
  final exchange = _exchangeClip(
    row,
    content,
    target.contestId,
    fallbackContestType,
  );
  if (call == null || exchange == null) return null;
  return QsoVoiceReplayPlan(
    content: content,
    request: QsoVoiceReplayRequest(
      accentDir: accentDir,
      phonicType: _phonicType(phonicTypeId),
      call: call,
      exchange: exchange,
    ),
  );
}

QsoVoiceReplayClip? _callClip(QsoResult row, ReplayContent content) {
  if (content == ReplayContent.exchangeOnly) {
    return const QsoVoiceReplayClip(text: '', phonicDirs: []);
  }
  final dirs = row.callPhonicDirs;
  if (dirs == null || row.correctCall.isEmpty) return null;
  return QsoVoiceReplayClip(text: row.correctCall, phonicDirs: dirs);
}

QsoVoiceReplayClip? _exchangeClip(
  QsoResult row,
  ReplayContent content,
  String? contestId,
  ContestType? fallbackContestType,
) {
  if (content == ReplayContent.callOnly) {
    return const QsoVoiceReplayClip(text: '', phonicDirs: []);
  }
  final dirs = row.exchangePhonicDirs;
  final spoken = _spokenExchange(row, contestId, fallbackContestType);
  if (dirs == null || spoken.isEmpty) return null;
  return QsoVoiceReplayClip(text: spoken, phonicDirs: dirs);
}

PhonicType _phonicType(String id) => PhonicType.values.firstWhere(
  (type) => type.name == id,
  orElse: () => PhonicType.standard,
);

String _spokenExchange(
  QsoResult row,
  String? contestId,
  ContestType? fallback,
) {
  final stored = row.exchangeReadText;
  if (stored != null && stored.isNotEmpty) return stored;
  if (contestId != null) {
    final definition = ContestRegistry.byIdOrNull(
      ContestRegistry.canonicalId(contestId),
    );
    return definition?.formatReceivedExchangeForAudio(row.correctExchange) ??
        '';
  }
  return fallback?.formatExchangeForAudio(row.correctExchange) ?? '';
}
