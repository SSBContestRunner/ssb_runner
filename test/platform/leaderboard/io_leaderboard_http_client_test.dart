import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_http_client.dart';

class _FakeHttpHeaders implements HttpHeaders {
  new([Map<String, List<String>>? initial])
    : _values = {
        for (final entry in (initial ?? const <String, List<String>>{}).entries)
          entry.key.toLowerCase(): List<String>.of(entry.value),
      };

  final Map<String, List<String>> _values;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _values[name.toLowerCase()] = <String>['$value'];
  }

  @override
  String? value(String name) {
    final values = _values[name.toLowerCase()];
    return values == null || values.isEmpty ? null : values.join(',');
  }

  @override
  void forEach(void Function(String name, List<String> values) action) {
    _values.forEach(action);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeReply {
  new({
    this.statusCode = 200,
    this.headers = const <String, List<String>>{},
    this.chunks = const <List<int>>[],
    this.contentLength = -1,
    this.stream,
  });

  final int statusCode;
  final Map<String, List<String>> headers;
  final List<List<int>> chunks;
  final int contentLength;
  final Stream<List<int>>? stream;
}

class _FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  new(this._reply)
    : _stream = _reply.stream ?? Stream<List<int>>.fromIterable(_reply.chunks);

  final _FakeReply _reply;
  final Stream<List<int>> _stream;

  @override
  int get statusCode => _reply.statusCode;

  @override
  int get contentLength => _reply.contentLength;

  @override
  HttpHeaders get headers => _FakeHttpHeaders(_reply.headers);

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return _stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRequest implements HttpClientRequest {
  new(this._client, this.uri);

  final _FakeHttpClient _client;

  @override
  final Uri uri;

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  bool followRedirects = true;

  @override
  int contentLength = -1;

  final List<int> body = <int>[];

  @override
  void add(List<int> data) => body.addAll(data);

  @override
  Future<HttpClientResponse> close() {
    final error = _client.closeError;
    if (error != null) {
      return Future<HttpClientResponse>.error(error);
    }
    final pending = _client.closeCompleter;
    if (pending != null) {
      return pending.future;
    }
    return Future<HttpClientResponse>.syncValue(
      _FakeResponse(_client.replies.removeAt(0)),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClient implements HttpClient {
  final List<Uri> openedUris = <Uri>[];
  final List<String> openedMethods = <String>[];
  final List<_FakeRequest> requests = <_FakeRequest>[];
  final List<_FakeReply> replies = <_FakeReply>[];
  Exception? openError;
  Exception? closeError;
  Completer<HttpClientRequest>? openCompleter;
  Completer<HttpClientResponse>? closeCompleter;
  int closeCalls = 0;
  bool? closeForce;

  void reply(_FakeReply reply) => replies.add(reply);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    openedUris.add(url);
    openedMethods.add(method);
    final error = openError;
    if (error != null) {
      return Future<HttpClientRequest>.error(error);
    }
    final pending = openCompleter;
    if (pending != null) {
      return pending.future;
    }
    final request = _FakeRequest(this, url);
    requests.add(request);
    return Future<HttpClientRequest>.syncValue(request);
  }

  @override
  void close({bool force = false}) {
    closeCalls++;
    closeForce = force;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Matcher _throwsFailure(LeaderboardTransportFailure failure) {
  return throwsA(
    isA<LeaderboardTransportException>().having(
      (error) => error.reason,
      'reason',
      failure,
    ),
  );
}

void main() {
  test(
    'sends headers and body, returning lowercase headers and bytes',
    () async {
      final client = _FakeHttpClient()
        ..reply(
          _FakeReply(
            headers: const <String, List<String>>{
              'Content-Type': <String>['application/json'],
              'X-Multi': <String>['a', 'b'],
            },
            chunks: const <List<int>>[
              <int>[1, 2],
              <int>[3],
            ],
          ),
        );
      final transport = IoLeaderboardHttpClient(client: client);
      addTearDown(transport.close);

      final response = await transport.send(
        LeaderboardHttpRequest(
          method: 'POST',
          uri: Uri.parse('https://api.example.test/api/lb/v1/me/consent'),
          headers: const <String, String>{
            'Authorization': 'Bearer token',
            'content-type': 'application/json',
            'Content-Length': '999',
          },
          body: Uint8List.fromList(<int>[1, 2]),
        ),
      );

      expect(response.statusCode, 200);
      expect(response.isSuccess, isTrue);
      expect(response.headers, <String, String>{
        'content-type': 'application/json',
        'x-multi': 'a,b',
      });
      expect(response.body, <int>[1, 2, 3]);
      expect(client.openedMethods, <String>['POST']);
      expect(
        client.openedUris.single.toString(),
        'https://api.example.test/api/lb/v1/me/consent',
      );
      final request = client.requests.single;
      expect(request.followRedirects, isFalse);
      expect(request.headers.value('authorization'), 'Bearer token');
      expect(request.headers.value('content-type'), 'application/json');
      expect(request.headers.value('content-length'), isNull);
      expect(request.contentLength, 2);
      expect(request.body, <int>[1, 2]);
    },
  );

  test('sends a body-less GET and accepts a loopback http url', () async {
    final client = _FakeHttpClient()
      ..reply(
        _FakeReply(
          statusCode: 201,
          chunks: const <List<int>>[
            <int>[9],
          ],
        ),
      );
    final transport = IoLeaderboardHttpClient(client: client);
    addTearDown(transport.close);

    final response = await transport.send(
      LeaderboardHttpRequest(
        method: 'GET',
        uri: Uri.parse('http://127.0.0.1:8787/api/lb/v1/me'),
      ),
    );

    expect(response.statusCode, 201);
    expect(response.body, <int>[9]);
    final request = client.requests.single;
    expect(request.contentLength, -1);
    expect(request.body, isEmpty);
  });

  test('rejects non-https non-loopback and relative uris', () async {
    final client = _FakeHttpClient();
    final transport = IoLeaderboardHttpClient(client: client);
    addTearDown(transport.close);

    for (final uri in <Uri>[
      Uri.parse('http://example.test/api'),
      Uri.parse('ftp://example.test/api'),
      Uri.parse('/api/lb/v1/me'),
    ]) {
      await expectLater(
        transport.send(LeaderboardHttpRequest(method: 'GET', uri: uri)),
        _throwsFailure(LeaderboardTransportFailure.insecure),
      );
    }
    expect(client.openedUris, isEmpty);
  });

  test('maps open and close errors to failure categories', () async {
    final cases = <(Exception, LeaderboardTransportFailure)>[
      (const SocketException('down'), LeaderboardTransportFailure.offline),
      (const HandshakeException('tls'), LeaderboardTransportFailure.offline),
      (TimeoutException('slow'), LeaderboardTransportFailure.timeout),
      (const FormatException('boom'), LeaderboardTransportFailure.http),
      (const HttpException('bad'), LeaderboardTransportFailure.http),
    ];
    for (final entry in cases) {
      final openClient = _FakeHttpClient()..openError = entry.$1;
      final openTransport = IoLeaderboardHttpClient(client: openClient);
      addTearDown(openTransport.close);
      await expectLater(
        openTransport.send(
          LeaderboardHttpRequest(
            method: 'GET',
            uri: Uri.parse('https://api.example.test/api'),
          ),
        ),
        _throwsFailure(entry.$2),
      );
      expect(openClient.openedUris, hasLength(1));

      final closeClient = _FakeHttpClient()
        ..closeError = entry.$1
        ..reply(_FakeReply());
      final closeTransport = IoLeaderboardHttpClient(client: closeClient);
      addTearDown(closeTransport.close);
      await expectLater(
        closeTransport.send(
          LeaderboardHttpRequest(
            method: 'GET',
            uri: Uri.parse('https://api.example.test/api'),
          ),
        ),
        _throwsFailure(entry.$2),
      );
    }
  });

  test('times out when opening the connection hangs', () async {
    final client = _FakeHttpClient()
      ..openCompleter = Completer<HttpClientRequest>();
    final transport = IoLeaderboardHttpClient(
      client: client,
      timeouts: const LeaderboardHttpTimeouts(
        connect: Duration(milliseconds: 40),
        idle: Duration(seconds: 1),
        overall: Duration(seconds: 2),
      ),
    );
    addTearDown(transport.close);

    await expectLater(
      transport.send(
        LeaderboardHttpRequest(
          method: 'GET',
          uri: Uri.parse('https://api.example.test/api'),
        ),
      ),
      _throwsFailure(LeaderboardTransportFailure.timeout),
    );
  });

  test('times out when response headers stall past idle', () async {
    final client = _FakeHttpClient()
      ..closeCompleter = Completer<HttpClientResponse>();
    final transport = IoLeaderboardHttpClient(
      client: client,
      timeouts: const LeaderboardHttpTimeouts(
        connect: Duration(seconds: 1),
        idle: Duration(milliseconds: 40),
        overall: Duration(seconds: 2),
      ),
    );
    addTearDown(transport.close);

    await expectLater(
      transport.send(
        LeaderboardHttpRequest(
          method: 'GET',
          uri: Uri.parse('https://api.example.test/api'),
        ),
      ),
      _throwsFailure(LeaderboardTransportFailure.timeout),
    );
  });

  test('times out when the overall request bound expires', () async {
    final client = _FakeHttpClient()
      ..closeCompleter = Completer<HttpClientResponse>();
    final transport = IoLeaderboardHttpClient(
      client: client,
      timeouts: const LeaderboardHttpTimeouts(
        connect: Duration(seconds: 1),
        idle: Duration(seconds: 1),
        overall: Duration(milliseconds: 40),
      ),
    );
    addTearDown(transport.close);

    await expectLater(
      transport.send(
        LeaderboardHttpRequest(
          method: 'GET',
          uri: Uri.parse('https://api.example.test/api'),
        ),
      ),
      _throwsFailure(LeaderboardTransportFailure.timeout),
    );
  });

  test('times out when body chunks stop arriving past idle', () async {
    final controller = StreamController<List<int>>();
    addTearDown(controller.close);
    final client = _FakeHttpClient()
      ..reply(_FakeReply(stream: controller.stream));
    final transport = IoLeaderboardHttpClient(
      client: client,
      timeouts: const LeaderboardHttpTimeouts(
        connect: Duration(seconds: 1),
        idle: Duration(milliseconds: 40),
        overall: Duration(seconds: 2),
      ),
    );
    addTearDown(transport.close);

    await expectLater(
      transport.send(
        LeaderboardHttpRequest(
          method: 'GET',
          uri: Uri.parse('https://api.example.test/api'),
        ),
      ),
      _throwsFailure(LeaderboardTransportFailure.timeout),
    );
  });

  test('rejects declared content length beyond the body cap', () async {
    final client = _FakeHttpClient()..reply(_FakeReply(contentLength: 5));
    final transport = IoLeaderboardHttpClient(
      client: client,
      limits: const LeaderboardHttpLimits(maxBodyBytes: 4),
    );
    addTearDown(transport.close);

    await expectLater(
      transport.send(
        LeaderboardHttpRequest(
          method: 'GET',
          uri: Uri.parse('https://api.example.test/api'),
        ),
      ),
      _throwsFailure(LeaderboardTransportFailure.tooLarge),
    );
  });

  test('rejects streamed bodies that exceed the cap', () async {
    final client = _FakeHttpClient()
      ..reply(
        _FakeReply(
          chunks: const <List<int>>[
            <int>[1, 2, 3],
            <int>[4, 5],
          ],
        ),
      );
    final transport = IoLeaderboardHttpClient(
      client: client,
      limits: const LeaderboardHttpLimits(maxBodyBytes: 4),
    );
    addTearDown(transport.close);

    await expectLater(
      transport.send(
        LeaderboardHttpRequest(
          method: 'GET',
          uri: Uri.parse('https://api.example.test/api'),
        ),
      ),
      _throwsFailure(LeaderboardTransportFailure.tooLarge),
    );
  });

  test('closes the underlying client forcefully', () {
    final client = _FakeHttpClient();

    IoLeaderboardHttpClient(client: client).close();

    expect(client.closeCalls, 1);
    expect(client.closeForce, isTrue);
  });

  test('default client talks to a loopback HTTP server', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      request.response
        ..statusCode = 201
        ..headers.contentType = ContentType.json
        ..headers.set('X-Server', 'ok')
        ..write('{"echo":"$body"}');
      await request.response.close();
    });
    addTearDown(() async {
      await subscription.cancel();
      await server.close(force: true);
    });
    final transport = IoLeaderboardHttpClient();
    addTearDown(transport.close);

    final response = await transport.send(
      LeaderboardHttpRequest(
        method: 'POST',
        uri: Uri.parse('http://127.0.0.1:${server.port}/echo'),
        headers: const <String, String>{'content-type': 'application/json'},
        body: Uint8List.fromList(utf8.encode('{"a":1}')),
      ),
    );

    expect(response.statusCode, 201);
    expect(response.headers['x-server'], 'ok');
    expect(response.headers['content-type'], contains('application/json'));
    expect(response.text, '{"echo":"{"a":1}"}');
  });
}
