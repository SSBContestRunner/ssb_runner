import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:catcher_2/model/platform_type.dart';
import 'package:catcher_2/model/report.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/crash_payload.dart';
import 'package:ssb_runner/logging/crash_result.dart';
import 'package:ssb_runner/logging/log_location.dart';
import 'package:ssb_runner/logging/log_session.dart';
import 'package:ssb_runner/platform/crash/crash_reporter_native.dart';

const String _token = 'secret-token';
const String _issuesPath = '/repos/SSBContestRunner/ssb_runner/issues';

const List<String> _capturedHeaders = <String>[
  HttpHeaders.authorizationHeader,
  HttpHeaders.acceptHeader,
  HttpHeaders.contentTypeHeader,
  HttpHeaders.userAgentHeader,
  'X-GitHub-Api-Version',
];

class _RecordedRequest {
  const new({
    required this.method,
    required this.path,
    required this.query,
    required this.body,
    required this.headers,
  });

  final String method;
  final String path;
  final String query;
  final String body;
  final Map<String, String> headers;
}

class _StubResponse {
  const new(this.statusCode, [this.body = '']);

  final int statusCode;
  final String body;
}

/// Crash report with a fixed clock and stack so the payload is deterministic.
Report _report() => Report(
  StateError('boom'),
  '#0      main.<anonymous closure> (file:///app/run.dart:12:5)\n'
  '#1      _rootRun (dart:async/zone.dart:1399:13)',
  DateTime.utc(2026, 12, 12, 10, 30),
  <String, dynamic>{'computerName': 'private-host', 'osName': 'macOS'},
  <String, dynamic>{'locale': 'en'},
  <String, dynamic>{},
  null,
  PlatformType.macOS,
  null,
);

Future<CrashIssuePayload> _payload() => buildCrashIssuePayload(_report());

Future<void> _serve(
  HttpRequest request,
  List<_RecordedRequest> requests,
  List<_StubResponse> stubs,
) async {
  final body = await utf8.decoder.bind(request).join();
  requests.add(
    _RecordedRequest(
      method: request.method,
      path: request.uri.path,
      query: request.uri.query,
      body: body,
      headers: <String, String>{
        for (final name in _capturedHeaders)
          name: request.headers.value(name) ?? '',
      },
    ),
  );

  final stub = stubs.removeAt(0);
  request.response.statusCode = stub.statusCode;
  if (stub.body.isNotEmpty) {
    request.response.write(stub.body);
  }
  await request.response.close();
}

void main() {
  late List<_RecordedRequest> requests;
  late List<_StubResponse> stubs;
  late AppLogger logger;
  late Uri apiBase;

  setUp(() async {
    requests = <_RecordedRequest>[];
    stubs = <_StubResponse>[];

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen(
      (request) => unawaited(_serve(request, requests, stubs)),
    );
    addTearDown(() async {
      await subscription.cancel();
      await server.close(force: true);
    });
    apiBase = Uri.parse('http://${server.address.address}:${server.port}');

    logger = AppLogger.memoryBacked();
    installLogger(logger);
    addTearDown(() => installLogger(AppLogger.consoleOnly()));

    PackageInfo.setMockInitialValues(
      appName: 'SSB Runner',
      packageName: 'ssb_runner',
      version: '0.4.0',
      buildNumber: '400002',
      buildSignature: '',
    );

    // The payload embeds the diagnostic summary. Pointing the log location at a
    // path that does not exist keeps the tail empty without writing anything.
    LogSession.location = const LogLocation(
      path: '/nonexistent-ssb-runner/log',
      fallbackIndex: 0,
    );
    addTearDown(() => LogSession.location = null);
  });

  test(
    'an empty token disables the reporter without calling the API',
    () async {
      final result = await submitCrashReportTo(
        report: _report(),
        token: '',
        apiBase: apiBase,
      );

      expect(result.outcome, CrashReportOutcome.disabled);
      expect(result.issueUrl, isNull);
      expect(requests, isEmpty);
      expect(
        logger.diagnosticLines.any(
          (line) => line.contains('no build token configured'),
        ),
        isTrue,
      );
    },
  );

  test('appends a comment when an open issue carries the same title', () async {
    final payload = await _payload();
    stubs.addAll(<_StubResponse>[
      _StubResponse(
        200,
        jsonEncode(<Object?>[
          'junk',
          <String, Object?>{
            'number': 1,
            'title': payload.title,
            'pull_request': <String, Object?>{},
          },
          <String, Object?>{
            'number': 5,
            'title': 'another crash',
            'html_url': 'https://example.test/issues/5',
          },
          <String, Object?>{
            'number': 7,
            'title': payload.title,
            'html_url': 'https://example.test/issues/7',
          },
        ]),
      ),
      const _StubResponse(201, '{}'),
    ]);

    final result = await submitCrashReportTo(
      report: _report(),
      token: _token,
      apiBase: apiBase,
    );

    expect(result.outcome, CrashReportOutcome.duplicate);
    expect(result.issueUrl, Uri.parse('https://example.test/issues/7'));
    expect(requests, hasLength(2));

    expect(requests[0].method, 'GET');
    expect(requests[0].path, _issuesPath);
    expect(requests[0].query, 'state=open&per_page=100');

    // The pull request entry and the other title are skipped; the matching
    // issue number is used for the comment.
    expect(requests[1].method, 'POST');
    expect(requests[1].path, '$_issuesPath/7/comments');
    expect(jsonDecode(requests[1].body), <String, Object?>{
      'body': payload.duplicateComment,
    });
  });

  test('keeps a duplicate whose issue has no usable url', () async {
    final payload = await _payload();
    stubs.addAll(<_StubResponse>[
      _StubResponse(
        200,
        jsonEncode(<Object?>[
          <String, Object?>{'number': 9, 'title': payload.title},
        ]),
      ),
      const _StubResponse(201, '{}'),
    ]);

    final result = await submitCrashReportTo(
      report: _report(),
      token: _token,
      apiBase: apiBase,
    );

    expect(result.outcome, CrashReportOutcome.duplicate);
    expect(result.issueUrl, isNull);
    expect(requests[1].path, '$_issuesPath/9/comments');
  });

  test('creates an issue when no open duplicate matches', () async {
    final payload = await _payload();
    stubs.addAll(<_StubResponse>[
      const _StubResponse(200, '[]'),
      const _StubResponse(
        201,
        '{"number": 42, "html_url": "https://example.test/issues/42"}',
      ),
    ]);

    final result = await submitCrashReportTo(
      report: _report(),
      token: _token,
      apiBase: apiBase,
    );

    expect(result.outcome, CrashReportOutcome.created);
    expect(result.issueUrl, Uri.parse('https://example.test/issues/42'));
    expect(requests, hasLength(2));
    expect(requests[1].method, 'POST');
    expect(requests[1].path, _issuesPath);

    final created = jsonDecode(requests[1].body) as Map<String, dynamic>;
    expect(created['title'], payload.title);
    expect(
      payload.title,
      startsWith('[crash] StateError · 0.4.0+400002 · macOS'),
    );
    final body = created['body'] as String;
    expect(
      body,
      contains('<!-- generated by the SSB Runner crash reporter -->'),
    );
    expect(body, contains('**Platform:** `macOS`'));
    expect(body, contains('Bad state: boom'));
    expect(created['labels'], <String>['crash']);
  });

  test('maps a non-2xx answer to failed and clips a long response', () async {
    stubs.add(_StubResponse(500, 'x' * 900));

    final result = await submitCrashReportTo(
      report: _report(),
      token: _token,
      apiBase: apiBase,
    );

    expect(result.outcome, CrashReportOutcome.failed);
    expect(result.issueUrl, isNull);
    expect(
      logger.diagnosticLines.any(
        (line) => line.contains('crash issue submission failed'),
      ),
      isTrue,
    );

    final errorLine = logger.diagnosticLines.firstWhere(
      (line) => line.contains('GitHub API returned 500'),
    );
    // 500 characters of response are kept, including the '...' suffix.
    expect(errorLine, contains('x' * 497));
    expect(errorLine, isNot(contains('x' * 498)));
  });

  test('keeps a short error body unchanged', () async {
    stubs.add(const _StubResponse(403, 'Forbidden'));

    final result = await submitCrashReportTo(
      report: _report(),
      token: _token,
      apiBase: apiBase,
    );

    expect(result.outcome, CrashReportOutcome.failed);
    final errorLine = logger.diagnosticLines.firstWhere(
      (line) => line.contains('GitHub API returned 403'),
    );
    expect(errorLine, contains('GitHub API returned 403: Forbidden'));
  });

  test('treats an empty 2xx body as no duplicate', () async {
    stubs.addAll(<_StubResponse>[
      const _StubResponse(200),
      const _StubResponse(
        201,
        '{"html_url": "http://example.test:not-a-port"}',
      ),
    ]);

    final result = await submitCrashReportTo(
      report: _report(),
      token: _token,
      apiBase: apiBase,
    );

    expect(result.outcome, CrashReportOutcome.created);
    expect(result.issueUrl, isNull);
    expect(requests, hasLength(2));
  });

  test('treats a non-object creation answer as no issue url', () async {
    stubs.addAll(<_StubResponse>[
      const _StubResponse(200, '[]'),
      const _StubResponse(201, '[]'),
    ]);

    final result = await submitCrashReportTo(
      report: _report(),
      token: _token,
      apiBase: apiBase,
    );

    expect(result.outcome, CrashReportOutcome.created);
    expect(result.issueUrl, isNull);
  });

  test('authorizes every request with the bearer token', () async {
    stubs.addAll(<_StubResponse>[
      const _StubResponse(200, '[]'),
      const _StubResponse(201, '{}'),
    ]);

    await submitCrashReportTo(
      report: _report(),
      token: _token,
      apiBase: apiBase,
    );

    for (final request in requests) {
      expect(
        request.headers[HttpHeaders.authorizationHeader],
        'Bearer $_token',
      );
      expect(
        request.headers[HttpHeaders.acceptHeader],
        'application/vnd.github+json',
      );
      expect(
        request.headers[HttpHeaders.contentTypeHeader],
        'application/json; charset=utf-8',
      );
      expect(
        request.headers[HttpHeaders.userAgentHeader],
        'ssb-runner-crash-reporter',
      );
      expect(request.headers['X-GitHub-Api-Version'], '2022-11-28');
    }
  });

  test('crash issue reporting is disabled without a build token', () {
    expect(crashIssueReportingEnabled, isFalse);
  });

  test(
    'the production entry point stays offline without a build token',
    () async {
      final result = await submitCrashReport(_report());

      expect(result.outcome, CrashReportOutcome.disabled);
      expect(requests, isEmpty);
    },
  );
}
