import 'dart:convert';
import 'dart:js_interop';

import 'package:catcher_2/model/report.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/logging/crash_payload.dart';
import 'package:ssb_runner/logging/crash_result.dart';
import 'package:ssb_runner/platform/crash/crash_verification.dart';
import 'package:ssb_runner/platform/crash/crash_verification_token.dart';
import 'package:web/web.dart' as web;

/// Worker route used by web builds. It is same-origin, so there is no CORS
/// preflight and the page never carries a GitHub token.
///
/// Empty by default: a purely static deployment has no `/api/crash` endpoint,
/// and posting to it would only produce 404 noise. Set the route at build time
/// (`--dart-define=CRASH_PROXY_URL=/api/crash`) when a proxy exists.
const String _proxyUrl = String.fromEnvironment('CRASH_PROXY_URL');

/// Whether this build has a crash proxy to talk to.
bool get crashIssueReportingEnabled => _proxyUrl.isNotEmpty;

/// Sends the accepted report to the Cloudflare Worker.
Future<CrashSubmission> submitCrashReport(Report report) async {
  // Always consume any pending single-use token upfront so it can never be
  // replayed across calls even if reporting is disabled or fails.
  final turnstileToken = takePendingCrashVerificationToken();

  if (_proxyUrl.isEmpty) {
    log.info(
      'crash issue reporting disabled: no proxy url configured',
      tag: 'crash',
    );
    return const CrashSubmission(outcome: CrashReportOutcome.disabled);
  }

  if (_verificationMissing(turnstileToken)) {
    log.warn(
      'crash report blocked: missing Turnstile verification token',
      tag: 'crash',
    );
    return const CrashSubmission(outcome: CrashReportOutcome.failed);
  }

  try {
    return await _post(report, turnstileToken);
  } on Object catch (error, stackTrace) {
    log.error(
      'crash report submission failed',
      tag: 'crash',
      error: CaughtError(error, stackTrace),
    );
    return const CrashSubmission(outcome: CrashReportOutcome.failed);
  }
}

bool _verificationMissing(String? turnstileToken) {
  if (!crashVerificationRequired) {
    return false;
  }
  return turnstileToken == null || turnstileToken.isEmpty;
}

Future<CrashSubmission> _post(Report report, String? turnstileToken) async {
  final payload = await buildWebCrashPayload(report);
  final request = web.Request(
    _proxyUrl.toJS,
    web.RequestInit(
      method: 'POST',
      headers: _headers(turnstileToken, payload),
      body: jsonEncode(payload).toJS,
    ),
  );

  final response = await web.window.fetch(request).toDart;
  final text = (await response.text().toDart).toDart;
  return _outcome(response, text);
}

web.Headers _headers(String? turnstileToken, Map<String, Object?> payload) {
  final headers = web.Headers()..set('content-type', 'application/json');
  if (turnstileToken == null || turnstileToken.isEmpty) {
    return headers;
  }
  headers.set('x-turnstile-token', turnstileToken);
  payload['cf-turnstile-response'] = turnstileToken;
  return headers;
}

CrashSubmission _outcome(web.Response response, String text) {
  if (!response.ok) {
    return _rejected(response.status);
  }
  if (text.trim().isEmpty) {
    return const CrashSubmission(outcome: CrashReportOutcome.created);
  }
  return _submissionFrom(text);
}

CrashSubmission _rejected(int status) {
  if (status == 429) {
    log.warn('crash proxy rate limited', tag: 'crash');
    return const CrashSubmission(outcome: CrashReportOutcome.failed);
  }
  if (status == 403) {
    log.warn('crash proxy rejected verification', tag: 'crash');
    return const CrashSubmission(outcome: CrashReportOutcome.failed);
  }
  log.error(
    'crash proxy rejected the report',
    tag: 'crash',
    fields: <String, Object?>{'status': status},
  );
  return const CrashSubmission(outcome: CrashReportOutcome.failed);
}

CrashSubmission _submissionFrom(String text) {
  final decoded = jsonDecode(text);
  if (decoded is! Map<String, Object?>) {
    return const CrashSubmission(outcome: CrashReportOutcome.created);
  }

  final issueUrl = decoded['issueUrl'];
  return CrashSubmission(
    outcome: decoded['duplicate'] == true
        ? CrashReportOutcome.duplicate
        : CrashReportOutcome.created,
    issueUrl: issueUrl is String ? Uri.tryParse(issueUrl) : null,
  );
}
