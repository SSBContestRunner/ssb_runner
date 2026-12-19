import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_csrf.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http_client.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http_rules.dart';

void main() {
  group('LeaderboardHttp', () {
    test('request keeps method, uri, headers and body', () {
      final body = Uint8List.fromList(<int>[1, 2]);
      final request = LeaderboardHttpRequest(
        method: 'POST',
        uri: Uri.parse('https://api.example.test/api/lb/v1/players'),
        headers: const <String, String>{'content-type': 'application/json'},
        body: body,
      );

      expect(request.method, 'POST');
      expect(
        request.uri.toString(),
        'https://api.example.test/api/lb/v1/players',
      );
      expect(request.headers['content-type'], 'application/json');
      expect(request.body, same(body));

      final defaults = LeaderboardHttpRequest(
        method: 'GET',
        uri: Uri.parse('https://api.example.test/api/lb/v1/me'),
      );
      expect(defaults.headers, isEmpty);
      expect(defaults.body, isNull);
    });

    test('response decodes text and reports success only for 2xx', () {
      final ok = LeaderboardHttpResponse(
        statusCode: 200,
        headers: const <String, String>{'content-type': 'application/json'},
        body: Uint8List.fromList(utf8.encode('{"ok":true}')),
      );
      expect(ok.isSuccess, isTrue);
      expect(ok.text, '{"ok":true}');
      expect(ok.headers['content-type'], 'application/json');

      final malformed = LeaderboardHttpResponse(
        statusCode: 204,
        headers: const <String, String>{},
        body: Uint8List.fromList(<int>[0xff, 0x61]),
      );
      expect(malformed.isSuccess, isTrue);
      expect(malformed.text, contains('a'));

      expect(
        LeaderboardHttpResponse(
          statusCode: 199,
          headers: const <String, String>{},
          body: Uint8List(0),
        ).isSuccess,
        isFalse,
      );
      expect(
        LeaderboardHttpResponse(
          statusCode: 300,
          headers: const <String, String>{},
          body: Uint8List(0),
        ).isSuccess,
        isFalse,
      );
    });

    test('timeouts expose defaults and overrides', () {
      const defaults = LeaderboardHttpTimeouts();
      expect(defaults.connect, const Duration(seconds: 10));
      expect(defaults.idle, const Duration(seconds: 15));
      expect(defaults.overall, const Duration(seconds: 30));

      const custom = LeaderboardHttpTimeouts(
        connect: Duration(seconds: 1),
        idle: Duration(seconds: 2),
        overall: Duration(seconds: 3),
      );
      expect(custom.connect, const Duration(seconds: 1));
      expect(custom.idle, const Duration(seconds: 2));
      expect(custom.overall, const Duration(seconds: 3));
    });

    test('limits expose defaults and overrides', () {
      const defaults = LeaderboardHttpLimits();
      expect(defaults.maxBodyBytes, 2 * 1024 * 1024);
      expect(const LeaderboardHttpLimits(maxBodyBytes: 10).maxBodyBytes, 10);
    });

    test('failure carries reason and cause without translated copy', () {
      final cause = StateError('down');
      final error = LeaderboardTransportException(
        LeaderboardTransportFailure.offline,
        cause: cause,
      );

      expect(error.reason, LeaderboardTransportFailure.offline);
      expect(error.cause, same(cause));
      expect(error.toString(), contains('offline'));
      expect(LeaderboardTransportFailure.values, <LeaderboardTransportFailure>[
        LeaderboardTransportFailure.offline,
        LeaderboardTransportFailure.timeout,
        LeaderboardTransportFailure.http,
        LeaderboardTransportFailure.insecure,
        LeaderboardTransportFailure.tooLarge,
      ]);
    });

    test('native factory builds the IO client', () {
      final client = createLeaderboardHttpClient(
        timeouts: const LeaderboardHttpTimeouts(overall: Duration(seconds: 1)),
        limits: const LeaderboardHttpLimits(maxBodyBytes: 1024),
        webOriginOverride: Uri.parse('https://example.test'),
      );
      addTearDown(client.close);

      expect(client, isA<LeaderboardHttpClient>());
      final io = client as IoLeaderboardHttpClient;
      expect(io.timeouts.overall, const Duration(seconds: 1));
      expect(io.limits.maxBodyBytes, 1024);
    });
  });

  group('isAllowedLeaderboardUri', () {
    test('accepts https for any host', () {
      expect(
        isAllowedLeaderboardUri(
          Uri.parse('https://api.ssbrunner.com/api/lb/v1/me'),
        ),
        isTrue,
      );
    });

    test('accepts plain http only for loopback hosts', () {
      expect(
        isAllowedLeaderboardUri(Uri.parse('http://localhost:8787/api')),
        isTrue,
      );
      expect(
        isAllowedLeaderboardUri(Uri.parse('http://127.0.0.1:8787/api')),
        isTrue,
      );
      expect(
        isAllowedLeaderboardUri(Uri.parse('http://[::1]:8787/api')),
        isTrue,
      );
      expect(
        isAllowedLeaderboardUri(Uri.parse('http://example.test/api')),
        isFalse,
      );
      expect(
        isAllowedLeaderboardUri(Uri.parse('http://192.168.1.10/api')),
        isFalse,
      );
    });

    test('rejects other schemes and relative uris', () {
      expect(
        isAllowedLeaderboardUri(Uri.parse('ftp://example.test/api')),
        isFalse,
      );
      expect(isAllowedLeaderboardUri(Uri.parse('/api/lb/v1/me')), isFalse);
      expect(isAllowedLeaderboardUri(Uri.parse('file:///tmp/data')), isFalse);
    });
  });

  group('parseCsrfCookie', () {
    test('reads the named cookie among others', () {
      expect(parseCsrfCookie('a=1; lb_csrf=token-123; b=2'), 'token-123');
      expect(parseCsrfCookie('lb_csrf = spaced '), 'spaced');
      expect(parseCsrfCookie('other=1', name: 'other'), '1');
    });

    test('skips malformed, empty and unrelated cookie parts', () {
      expect(parseCsrfCookie(''), isNull);
      expect(parseCsrfCookie('a=1; b=2'), isNull);
      expect(parseCsrfCookie('lb_csrf='), isNull);
      expect(parseCsrfCookie('lb_csrf=; lb_csrf=second'), 'second');
      expect(parseCsrfCookie('=value; lb'), isNull);
      expect(parseCsrfCookie('lb_csrf_x=value'), isNull);
    });

    test('defines the cookie and header names', () {
      expect(leaderboardCsrfCookieName, 'lb_csrf');
      expect(leaderboardCsrfHeaderName, 'X-LB-CSRF');
    });
  });
}
