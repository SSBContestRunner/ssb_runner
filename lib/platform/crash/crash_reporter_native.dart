import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:catcher_2/model/report.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/crash_payload.dart';
import 'package:ssb_runner/logging/crash_result.dart';

/// Fine-grained token injected at build time with
/// `--build-dart-define CRASH_ISSUE_TOKEN=...`.
///
/// It is empty in local builds, which disables the reporter. The token is
/// scoped to this repository only and grants `Issues: Read and write`. Desktop
/// builds talk to GitHub directly; web builds use a proxy instead.
const String _configuredToken = String.fromEnvironment('CRASH_ISSUE_TOKEN');

const String _repositorySlug = 'SSBContestRunner/ssb_runner';
const String _apiVersion = '2022-11-28';
const Duration _requestTimeout = Duration(seconds: 15);
const List<String> _issueLabels = <String>['crash'];

/// Whether this build can publish crash reports to the issue tracker.
bool get crashIssueReportingEnabled => _configuredToken.isNotEmpty;

/// Files the accepted crash report as a GitHub issue.
Future<CrashSubmission> submitCrashReport(Report report) {
  return submitCrashReportTo(
    report: report,
    token: _configuredToken,
    apiBase: Uri.parse('https://api.github.com'),
  );
}

/// Files the accepted crash report against [apiBase] with [token].
///
/// Production always passes the build-time token, `api.github.com` and the
/// default timeout; the parameters exist so a test can point the reporter at a
/// loopback server without changing request building or outcome mapping
/// (docs/design/test_coverage_95_design.md §3, Seam #7).
@visibleForTesting
Future<CrashSubmission> submitCrashReportTo({
  required Report report,
  required String token,
  required Uri apiBase,
  Duration timeout = _requestTimeout,
}) async {
  if (token.isEmpty) {
    log.info(
      'crash issue reporting disabled: no build token configured',
      tag: 'crash',
    );
    return const CrashSubmission(outcome: CrashReportOutcome.disabled);
  }

  final api = _GitHubApi(base: apiBase, token: token, timeout: timeout);
  try {
    return await _submit(report, api);
  } on Object catch (error, stackTrace) {
    log.error(
      'crash issue submission failed',
      tag: 'crash',
      error: CaughtError(error, stackTrace),
    );
    return const CrashSubmission(outcome: CrashReportOutcome.failed);
  }
}

/// Appends to an open duplicate, or files a new issue.
Future<CrashSubmission> _submit(Report report, _GitHubApi api) async {
  final payload = await buildCrashIssuePayload(report);
  final duplicate = await _findOpenDuplicate(payload.title, api);
  if (duplicate != null) {
    return await _appendToDuplicate(duplicate, payload, api);
  }

  final issueUrl = await _createIssue(payload, api);
  return CrashSubmission(
    outcome: CrashReportOutcome.created,
    issueUrl: issueUrl,
  );
}

Future<CrashSubmission> _appendToDuplicate(
  _ExistingIssue duplicate,
  CrashIssuePayload payload,
  _GitHubApi api,
) async {
  await _appendComment(duplicate, payload.duplicateComment, api);
  log.info(
    'crash report appended to existing issue',
    tag: 'crash',
    fields: <String, Object?>{'issue': duplicate.number},
  );
  return CrashSubmission(
    outcome: CrashReportOutcome.duplicate,
    issueUrl: duplicate.htmlUrl,
  );
}

/// Endpoint, credentials and time bound of one GitHub API session.
class _GitHubApi {
  const new({required this.base, required this.token, required this.timeout});

  final Uri base;
  final String token;
  final Duration timeout;

  Uri get issues => base.replace(path: '/repos/$_repositorySlug/issues');

  Uri comments(int number) =>
      base.replace(path: '/repos/$_repositorySlug/issues/$number/comments');
}

class _ExistingIssue {
  const new({required this.number, required this.htmlUrl});

  final int number;
  final Uri? htmlUrl;
}

Future<_ExistingIssue?> _findOpenDuplicate(String title, _GitHubApi api) async {
  final response = await _request(
    'GET',
    api.issues.replace(
      queryParameters: <String, String>{'state': 'open', 'per_page': '100'},
    ),
    api: api,
  );
  if (response is! List<Object?>) {
    return null;
  }

  for (final item in response) {
    final issue = _matchIssue(item, title);
    if (issue != null) {
      return issue;
    }
  }

  return null;
}

_ExistingIssue? _matchIssue(Object? item, String title) {
  if (item is! Map<String, Object?>) {
    return null;
  }
  // The issues endpoint also returns pull requests.
  if (item.containsKey('pull_request')) {
    return null;
  }

  final number = item['number'];
  if (item['title'] != title || number is! int) {
    return null;
  }
  return _ExistingIssue(number: number, htmlUrl: _parseUrl(item['html_url']));
}

Future<Uri?> _createIssue(CrashIssuePayload payload, _GitHubApi api) async {
  final response = await _request(
    'POST',
    api.issues,
    body: <String, Object?>{
      'title': payload.title,
      'body': payload.body,
      'labels': _issueLabels,
    },
    api: api,
  );

  if (response is Map<String, Object?>) {
    return _parseUrl(response['html_url']);
  }
  return null;
}

Future<void> _appendComment(
  _ExistingIssue issue,
  String comment,
  _GitHubApi api,
) async {
  await _request(
    'POST',
    api.comments(issue.number),
    body: <String, Object?>{'body': comment},
    api: api,
  );
}

Future<Object?> _request(
  String method,
  Uri uri, {
  required _GitHubApi api,
  Map<String, Object?>? body,
}) async {
  final client = HttpClient()..connectionTimeout = api.timeout;

  try {
    final request = await client.openUrl(method, uri).timeout(api.timeout);
    request.headers
      ..set(HttpHeaders.authorizationHeader, 'Bearer ${api.token}')
      ..set(HttpHeaders.userAgentHeader, 'ssb-runner-crash-reporter')
      ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
      ..set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8')
      ..set('X-GitHub-Api-Version', _apiVersion);

    if (body != null) {
      request.write(jsonEncode(body));
    }

    final response = await request.close().timeout(api.timeout);
    final text = await utf8.decoder.bind(response).join().timeout(api.timeout);
    _throwOnError(response.statusCode, text, uri);

    if (text.trim().isEmpty) {
      return null;
    }
    return jsonDecode(text);
  } finally {
    client.close(force: true);
  }
}

void _throwOnError(int statusCode, String text, Uri uri) {
  if (statusCode >= 200 && statusCode < 300) {
    return;
  }
  throw HttpException(
    'GitHub API returned $statusCode: ${_clip(text, 500, suffix: '...')}',
    uri: uri,
  );
}

Uri? _parseUrl(Object? value) {
  if (value is String) {
    return Uri.tryParse(value);
  }
  return null;
}

String _clip(String value, int maxLength, {String suffix = ''}) {
  if (value.length <= maxLength) {
    return value;
  }

  final keep = maxLength - suffix.length;
  return '${value.substring(0, keep < 0 ? 0 : keep)}$suffix';
}
