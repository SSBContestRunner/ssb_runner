import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/update/io_update_transport.dart';
import 'package:ssb_runner/update/update.dart';

class _FakeHttpHeaders implements HttpHeaders {
  new([Map<String, List<String>>? initial])
    : _values = {
        for (final entry in (initial ?? const <String, List<String>>{}).entries)
          entry.key.toLowerCase(): List<String>.of(entry.value),
      };

  final Map<String, List<String>> _values;
  final List<String> removed = [];

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _values[name.toLowerCase()] = ['$value'];
  }

  @override
  void removeAll(String name) {
    final key = name.toLowerCase();
    removed.add(key);
    _values.remove(key);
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
  const new({
    this.statusCode = 200,
    this.headers = const <String, List<String>>{},
    this.chunks = const <List<int>>[],
  });

  final int statusCode;
  final Map<String, List<String>> headers;
  final List<List<int>> chunks;
}

class _FakeResponse extends Stream<List<int>> implements HttpClientResponse {
  new(this._reply);

  final _FakeReply _reply;

  @override
  int get statusCode => _reply.statusCode;

  @override
  HttpHeaders get headers => _FakeHttpHeaders(_reply.headers);

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable(_reply.chunks).listen(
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
  Future<HttpClientResponse> close() async {
    final error = _client.closeError;
    if (error != null) {
      throw error;
    }
    return _FakeResponse(_client.replies.removeAt(0));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClient implements HttpClient {
  final List<Uri> openedUris = [];
  final List<String> openedMethods = [];
  final List<_FakeRequest> requests = [];
  final List<_FakeReply> replies = [];
  Exception? openError;
  Exception? closeError;
  int closeCalls = 0;
  bool? closeForce;

  void reply(_FakeReply reply) => replies.add(reply);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    openedUris.add(url);
    openedMethods.add(method);
    final error = openError;
    if (error != null) {
      throw error;
    }
    final request = _FakeRequest(this, url);
    requests.add(request);
    return request;
  }

  @override
  void close({bool force = false}) {
    closeCalls++;
    closeForce = force;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _expectFailure(
  IoUpdateTransport transport, {
  required UpdateFailure failure,
  String? message,
}) async {
  await expectLater(
    transport.send('GET', Uri.parse('https://github.com/start')),
    throwsA(
      isA<UpdateException>()
          .having((error) => error.failure, 'failure', failure)
          .having((error) => error.message, 'message', message ?? anything),
    ),
  );
}

void main() {
  test('sends the request, forwards headers and wraps the response', () async {
    final client = _FakeHttpClient()
      ..reply(
        const _FakeReply(
          headers: {
            'Content-Type': ['application/json'],
            'X-Multi': ['a', 'b'],
          },
          chunks: [
            [1, 2],
            [3],
          ],
        ),
      );
    final transport = IoUpdateTransport(client: client);
    addTearDown(transport.close);

    final response = await transport.send(
      'GET',
      Uri.parse('https://github.com/SSBContestRunner/ssb_runner/releases'),
      headers: const {
        'authorization': 'Bearer token',
        'accept': 'application/json',
      },
    );

    expect(response.statusCode, 200);
    expect(response.headers['content-type'], 'application/json');
    expect(response.headers['x-multi'], 'a,b');
    expect(client.openedMethods, ['GET']);
    expect(
      client.openedUris.single.toString(),
      'https://github.com/SSBContestRunner/ssb_runner/releases',
    );
    final request = client.requests.single;
    expect(request.followRedirects, isFalse);
    expect(request.headers.value('Authorization'), 'Bearer token');
    expect(request.headers.value('accept'), 'application/json');
    expect((request.headers as _FakeHttpHeaders).removed, isEmpty);
    final body = await response.stream.expand((chunk) => chunk).toList();
    expect(body, [1, 2, 3]);
  });

  test(
    'follows allowed redirects and strips authorization after the first hop',
    () async {
      final client = _FakeHttpClient()
        ..reply(
          const _FakeReply(
            statusCode: 302,
            headers: {
              'Location': ['https://github.com/next'],
            },
          ),
        )
        ..reply(
          const _FakeReply(
            statusCode: 302,
            headers: {
              'Location': ['https://api.github.com/repos/1/asset'],
            },
          ),
        )
        ..reply(
          const _FakeReply(
            statusCode: 302,
            headers: {
              'Location': ['https://objects.githubusercontent.com/blob'],
            },
          ),
        )
        ..reply(
          const _FakeReply(
            chunks: [
              [9],
            ],
          ),
        );
      final transport = IoUpdateTransport(client: client);
      addTearDown(transport.close);

      final response = await transport.send(
        'GET',
        Uri.parse('https://mirror.example/start'),
        headers: const {'authorization': 'Bearer secret'},
      );

      expect(response.statusCode, 200);
      expect(await response.stream.expand((chunk) => chunk).toList(), [9]);
      expect(client.openedUris, [
        Uri.parse('https://mirror.example/start'),
        Uri.parse('https://github.com/next'),
        Uri.parse('https://api.github.com/repos/1/asset'),
        Uri.parse('https://objects.githubusercontent.com/blob'),
      ]);
      expect(
        client.requests.first.headers.value('authorization'),
        'Bearer secret',
      );
      for (final hop in client.requests.skip(1)) {
        expect(hop.headers.value('authorization'), isNull);
        expect(
          (hop.headers as _FakeHttpHeaders).removed,
          contains('authorization'),
        );
      }
    },
  );

  test('returns redirects without a location header as they are', () async {
    final client = _FakeHttpClient()
      ..reply(const _FakeReply(statusCode: 302, headers: {'location': []}));
    final transport = IoUpdateTransport(client: client);
    addTearDown(transport.close);

    final response = await transport.send(
      'GET',
      Uri.parse('https://github.com/start'),
    );

    expect(response.statusCode, 302);
    expect(client.openedUris, hasLength(1));
  });

  test('rejects insecure and disallowed redirect targets', () async {
    for (final location in const [
      'http://github.com/plain',
      'https://evil.example/file',
    ]) {
      final client = _FakeHttpClient()
        ..reply(
          _FakeReply(
            statusCode: 302,
            headers: {
              'location': [location],
            },
          ),
        );
      final transport = IoUpdateTransport(client: client);
      addTearDown(transport.close);
      await _expectFailure(
        transport,
        failure: UpdateFailure.http,
        message: 'disallowed redirect',
      );
      expect(client.openedUris, hasLength(1));
    }
  });

  test('aborts after five redirects', () async {
    final client = _FakeHttpClient();
    for (var i = 0; i < 6; i++) {
      client.reply(
        const _FakeReply(
          statusCode: 302,
          headers: {
            'location': ['https://github.com/next'],
          },
        ),
      );
    }
    final transport = IoUpdateTransport(client: client);
    addTearDown(transport.close);

    await _expectFailure(
      transport,
      failure: UpdateFailure.http,
      message: 'too many redirects',
    );
    expect(client.openedUris, hasLength(6));
  });

  test(
    'maps request-open and response-close errors to failure categories',
    () async {
      final cases = <(Exception, UpdateFailure)>[
        (const SocketException('down'), UpdateFailure.offline),
        (const HandshakeException('tls'), UpdateFailure.offline),
        (TimeoutException('slow'), UpdateFailure.timeout),
        (const FormatException('boom'), UpdateFailure.http),
      ];
      for (final entry in cases) {
        final openClient = _FakeHttpClient()..openError = entry.$1;
        final openTransport = IoUpdateTransport(client: openClient);
        addTearDown(openTransport.close);
        await _expectFailure(openTransport, failure: entry.$2);
        expect(openClient.openedUris, hasLength(1));

        final closeClient = _FakeHttpClient()
          ..closeError = entry.$1
          ..reply(const _FakeReply());
        final closeTransport = IoUpdateTransport(client: closeClient);
        addTearDown(closeTransport.close);
        await _expectFailure(closeTransport, failure: entry.$2);
      }
    },
  );

  test('closes the underlying client forcefully', () {
    final client = _FakeHttpClient();
    IoUpdateTransport(client: client).close();

    expect(client.closeCalls, 1);
    expect(client.closeForce, isTrue);
  });
}
