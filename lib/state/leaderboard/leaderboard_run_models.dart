import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_json_reader.dart';

/// Summary state of one pending or settled run (`GET /runs/{runId}/result`).
enum LeaderboardRunState { open, pending, settled, abandoned, expired, voided }

/// Server summary of one ranked run.
class LeaderboardRunResult {
  new _(Map<String, Object?> json)
    : runId = LeaderboardJson.nonEmptyString(json['runId'], 'runId'),
      state = _parseState(json['state']),
      initialStatus = LeaderboardJson.optionalText(json, 'initialStatus'),
      status = LeaderboardJson.optionalText(json, 'status'),
      reviewReason = LeaderboardJson.optionalText(json, 'reviewReason'),
      verifiedScore = LeaderboardJson.optionalInt(json, 'verifiedScore'),
      verifiedQsoCount = LeaderboardJson.optionalInt(json, 'verifiedQsoCount'),
      normalizedScore = LeaderboardJson.optionalNumber(json, 'normalizedScore'),
      rejectReason = LeaderboardJson.optionalText(json, 'rejectReason'),
      retryAfterSeconds = LeaderboardJson.optionalInt(json, 'retryAfter');

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, _resultKeys, 'run result');
    return LeaderboardRunResult._(json);
  }

  final String runId;
  final LeaderboardRunState state;
  final String? initialStatus;
  final String? status;
  final String? reviewReason;
  final int? verifiedScore;
  final int? verifiedQsoCount;
  final double? normalizedScore;
  final String? rejectReason;
  final int? retryAfterSeconds;

  bool get isSettled => state == LeaderboardRunState.settled;
  bool get isRejected => status == 'rejected' || initialStatus == 'rejected';

  Map<String, Object?> toJson() => <String, Object?>{
    'runId': runId,
    'state': state.name,
    'initialStatus': initialStatus,
    'status': status,
    'reviewReason': reviewReason,
    'verifiedScore': verifiedScore,
    'verifiedQsoCount': verifiedQsoCount,
    'normalizedScore': normalizedScore,
    'rejectReason': rejectReason,
    'retryAfter': retryAfterSeconds,
  };
}

/// `GET /runs/{runId}` owner-visible run detail (no truth or object keys).
class LeaderboardRunDetail {
  new _(Map<String, Object?> json)
    : runId = LeaderboardJson.nonEmptyString(json['runId'], 'runId'),
      status = LeaderboardJson.nonEmptyString(json['status'], 'status'),
      visibility = LeaderboardJson.nonEmptyString(
        json['visibility'],
        'visibility',
      ),
      result = _detailResult(json),
      finishedAtMs = LeaderboardJson.integer(
        json['finishedAtMs'],
        'finishedAtMs',
      ),
      served = _served(json['served']),
      answers = _answers(json['answers']);

  factory fromJson(Map<String, Object?> json) {
    LeaderboardJson.rejectUnknown(json, _detailKeys, 'run detail');
    return LeaderboardRunDetail._(json);
  }

  final String runId;
  final String status;
  final String visibility;
  final LeaderboardRunResult? result;
  final int finishedAtMs;
  final List<ServedEvent> served;
  final List<AnswerEvent> answers;
}

LeaderboardRunState _parseState(Object? value) {
  final text = LeaderboardJson.nonEmptyString(value, 'state');
  for (final state in LeaderboardRunState.values) {
    if (state.name == text) {
      return state;
    }
  }
  throw FormatException('unknown run state "$text"');
}

LeaderboardRunResult? _detailResult(Map<String, Object?> json) {
  final nested = LeaderboardJson.optionalMap(json, 'result');
  if (nested == null) {
    return null;
  }
  return LeaderboardRunResult.fromJson(<String, Object?>{
    ...nested,
    'runId': json['runId'],
    'state': 'settled',
  });
}

List<ServedEvent> _served(Object? value) {
  final items = LeaderboardJson.list(value, 'served');
  return <ServedEvent>[
    for (final item in items) _servedEvent(LeaderboardJson.map(item, 'served')),
  ];
}

ServedEvent _servedEvent(Map<String, Object?> json) {
  LeaderboardJson.rejectUnknown(json, const {'ordinal', 'atMs'}, 'served');
  return ServedEvent(
    ordinal: LeaderboardJson.integer(json['ordinal'], 'ordinal'),
    atMs: LeaderboardJson.integer(json['atMs'], 'atMs'),
  );
}

List<AnswerEvent> _answers(Object? value) {
  final items = LeaderboardJson.list(value, 'answers');
  return <AnswerEvent>[
    for (final item in items)
      _answerEvent(LeaderboardJson.map(item, 'answers')),
  ];
}

AnswerEvent _answerEvent(Map<String, Object?> json) {
  LeaderboardJson.rejectUnknown(json, const {
    'ordinal',
    'atMs',
    'callsign',
    'exchange',
  }, 'answer');
  return AnswerEvent(
    ordinal: LeaderboardJson.integer(json['ordinal'], 'ordinal'),
    atMs: LeaderboardJson.integer(json['atMs'], 'atMs'),
    callsign: LeaderboardJson.string(json['callsign'], 'callsign'),
    exchange: LeaderboardJson.string(json['exchange'], 'exchange'),
  );
}

const Set<String> _resultKeys = {
  'runId',
  'state',
  'initialStatus',
  'status',
  'reviewReason',
  'verifiedScore',
  'verifiedQsoCount',
  'normalizedScore',
  'rejectReason',
  'retryAfter',
};

const Set<String> _detailKeys = {
  'runId',
  'status',
  'visibility',
  'result',
  'finishedAtMs',
  'served',
  'answers',
};
