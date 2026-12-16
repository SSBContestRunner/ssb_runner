import 'dart:async';
import 'dart:typed_data';

/// Minimal streaming HTTP response consumed by the update client.
class UpdateHttpResponse {
  const new({
    required this.statusCode,
    required this.headers,
    required this.stream,
  });

  final int statusCode;

  /// Header names are lower-case.
  final Map<String, String> headers;
  final Stream<List<int>> stream;

  String? header(String name) => headers[name.toLowerCase()];
}

/// HTTP transport used by update checks and downloads.
///
/// Native builds wrap `dart:io` `HttpClient`; tests supply an in-memory fake.
abstract interface class UpdateTransport {
  Future<UpdateHttpResponse> send(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
  });

  /// Releases underlying connections.
  void close();
}

/// Request headers shared by metadata checks and asset downloads.
Map<String, String> updateRequestHeaders(
  String appVersion, {
  Map<String, String> extra = const {},
}) {
  return {'user-agent': 'SSB-Runner/$appVersion', ...extra};
}

/// Reads the full body of [response], failing when it exceeds [maxBytes].
Future<Uint8List> readUpdateBody(
  UpdateHttpResponse response,
  int maxBytes,
) async {
  final builder = BytesBuilder(copy: false);
  await for (final chunk in response.stream) {
    if (builder.length + chunk.length > maxBytes) {
      throw const FormatException('response body exceeds size limit');
    }
    builder.add(chunk);
  }
  return builder.takeBytes();
}
