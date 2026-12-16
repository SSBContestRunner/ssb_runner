import 'dart:async';
import 'dart:io';

import 'package:ssb_runner/update/update_errors.dart';
import 'package:ssb_runner/update/update_transport.dart';

/// `dart:io` HttpClient transport with bounded HTTPS redirects.
class IoUpdateTransport implements UpdateTransport {
  new({HttpClient? client}) : _client = client ?? _buildClient();

  final HttpClient _client;

  static HttpClient _buildClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 15)
    ..findProxy = HttpClient.findProxyFromEnvironment;

  @override
  Future<UpdateHttpResponse> send(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
  }) async {
    var current = uri;
    for (var hop = 0; hop <= 5; hop++) {
      final request = await _open(method, current, headers, hop);
      final response = await _close(request);
      final location = response.headers.value(HttpHeaders.locationHeader);
      final redirect = response.statusCode >= 300 && response.statusCode < 400;
      if (!redirect || location == null) {
        return _wrap(response);
      }
      await response.drain<void>();
      current = _redirectTarget(current, location);
      if (hop == 5) {
        throw const UpdateException(UpdateFailure.http, 'too many redirects');
      }
    }
    throw const UpdateException(UpdateFailure.http, 'too many redirects');
  }

  Future<HttpClientRequest> _open(
    String method,
    Uri uri,
    Map<String, String> headers,
    int hop,
  ) async {
    if (uri.scheme != 'https' || uri.host.isEmpty) {
      throw const UpdateException(UpdateFailure.http, 'insecure redirect');
    }
    if (hop > 0 && !_allowedHost(uri.host)) {
      throw const UpdateException(
        UpdateFailure.http,
        'unexpected redirect host',
      );
    }
    try {
      final request = await _client.openUrl(method, uri);
      request.followRedirects = false;
      headers.forEach(request.headers.set);
      if (hop > 0) {
        request.headers.removeAll(HttpHeaders.authorizationHeader);
      }
      return request;
    } on SocketException {
      throw const UpdateException(UpdateFailure.offline);
    } on HandshakeException {
      throw const UpdateException(UpdateFailure.offline);
    } on TimeoutException {
      throw const UpdateException(UpdateFailure.timeout);
    } on Object {
      throw const UpdateException(UpdateFailure.http);
    }
  }

  Future<HttpClientResponse> _close(HttpClientRequest request) async {
    try {
      return await request.close();
    } on SocketException {
      throw const UpdateException(UpdateFailure.offline);
    } on HandshakeException {
      throw const UpdateException(UpdateFailure.offline);
    } on TimeoutException {
      throw const UpdateException(UpdateFailure.timeout);
    } on Object {
      throw const UpdateException(UpdateFailure.http);
    }
  }

  Uri _redirectTarget(Uri current, String location) {
    final resolved = current.resolve(location);
    if (resolved.scheme != 'https' || !_allowedHost(resolved.host)) {
      throw const UpdateException(UpdateFailure.http, 'disallowed redirect');
    }
    return resolved;
  }

  bool _allowedHost(String host) {
    final normalized = host.toLowerCase();
    return normalized == 'github.com' ||
        normalized == 'api.github.com' ||
        normalized.endsWith('.githubusercontent.com');
  }

  UpdateHttpResponse _wrap(HttpClientResponse response) {
    final headers = <String, String>{};
    response.headers.forEach((name, values) {
      headers[name.toLowerCase()] = values.join(',');
    });
    return UpdateHttpResponse(
      statusCode: response.statusCode,
      headers: headers,
      stream: response,
    );
  }

  @override
  void close() => _client.close(force: true);
}
