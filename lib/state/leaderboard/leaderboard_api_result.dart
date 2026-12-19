part of 'leaderboard_api_client.dart';

Future<LeaderboardSubmitResult> _submitResult(
  LeaderboardApiClient client,
  String runId,
  SubmissionPayload payload,
) async {
  final response = await _send(
    client,
    _ApiCall(
      method: 'POST',
      path: 'runs/$runId/result',
      body: _submissionBytes(payload),
    ),
  );
  final status = response.statusCode;
  if (status == 200) {
    return _submitSettled(response);
  }
  if (status == 202) {
    return _submitPending(response);
  }
  if (status == 422) {
    return _submitRejected(response);
  }
  throw _problemFor(response);
}

LeaderboardSubmitResult _submitSettled(LeaderboardHttpResponse response) {
  final json = _decodeObject(response);
  return _parseOrInvalid(response.statusCode, () {
    LeaderboardJson.rejectUnknown(json, _settledKeys, 'submission result');
    final duplicate = LeaderboardJson.boolean(json['duplicate'], 'duplicate');
    final resultMap = <String, Object?>{...json}..remove('duplicate');
    resultMap['state'] = 'settled';
    return LeaderboardSubmitResult(
      outcome: LeaderboardSubmitOutcome.settled,
      settled: LeaderboardSettledAck(
        runResult: LeaderboardRunResult.fromJson(resultMap),
        duplicate: duplicate,
      ),
    );
  });
}

LeaderboardSubmitResult _submitPending(LeaderboardHttpResponse response) {
  if (response.text.trim().isEmpty) {
    return LeaderboardSubmitResult(
      outcome: LeaderboardSubmitOutcome.pending,
      retryAfterSeconds: _retryAfterFor(response, null) ?? 30,
    );
  }
  final json = _decodeObject(response);
  return _parseOrInvalid(response.statusCode, () {
    LeaderboardJson.rejectUnknown(json, _pendingKeys, 'pending response');
    final state = LeaderboardJson.optionalText(json, 'state');
    if (state != null && state != 'pending') {
      throw FormatException('unexpected pending state "$state"');
    }
    return LeaderboardSubmitResult(
      outcome: LeaderboardSubmitOutcome.pending,
      retryAfterSeconds: _retryAfterFor(response, json) ?? 30,
    );
  });
}

LeaderboardSubmitResult _submitRejected(LeaderboardHttpResponse response) {
  final json = _decodeObject(response);
  return _parseOrInvalid(response.statusCode, () {
    return LeaderboardSubmitResult(
      outcome: LeaderboardSubmitOutcome.rejected,
      rejected: LeaderboardRejection(
        code: LeaderboardJson.nonEmptyString(json['code'], 'code'),
        rejectReason: LeaderboardJson.optionalText(json, 'rejectReason'),
      ),
    );
  });
}

Future<LeaderboardRunResult> _getResult(
  LeaderboardApiClient client,
  String runId,
) {
  final call = _ApiCall(method: 'GET', path: 'runs/$runId/result');
  return _requestParsed(client, call, LeaderboardRunResult.fromJson);
}

Future<LeaderboardRunDetail> _getRunDetail(
  LeaderboardApiClient client,
  String runId,
) {
  final call = _ApiCall(method: 'GET', path: 'runs/$runId');
  return _requestParsed(client, call, LeaderboardRunDetail.fromJson);
}

Future<LeaderboardRunVisibilityResult> _setRunVisibility(
  LeaderboardApiClient client,
  String runId,
  String recoveryCode,
  String action,
) {
  final call = _ApiCall(
    method: 'POST',
    path: 'me/runs/$runId/$action',
    body: _jsonBytes(<String, Object?>{'recoveryCode': recoveryCode}),
  );
  return _requestParsed(client, call, LeaderboardRunVisibilityResult.fromJson);
}

const Set<String> _settledKeys = {
  'runId',
  'initialStatus',
  'status',
  'reviewReason',
  'verifiedScore',
  'verifiedQsoCount',
  'normalizedScore',
  'rejectReason',
  'duplicate',
};

const Set<String> _pendingKeys = {'state', 'retryAfter'};
