import 'dart:async';
import 'dart:typed_data';

import 'package:ssb_runner/update/update_errors.dart';
import 'package:ssb_runner/update/update_source_config.dart';
import 'package:ssb_runner/update/update_transport.dart';

/// Bounded HTTP GET helper shared by discovery and manifest fetching.
class UpdateFetcher {
  const new({required this.transport, required this.config});

  final UpdateTransport transport;
  final UpdateSourceConfig config;

  /// GETs [uri] and reads at most [maxBytes].
  ///
  /// A 404 maps to [UpdateFailure.unsupported], any other non-200 status to
  /// [UpdateFailure.http], transport errors to offline/timeout and oversized
  /// or malformed bodies to format.
  Future<Uint8List> getBody(
    Uri uri, {
    required int maxBytes,
    required Duration timeout,
  }) async {
    final UpdateHttpResponse response;
    try {
      response = await transport
          .send('GET', uri, headers: updateRequestHeaders(config.appVersion))
          .timeout(timeout);
    } on TimeoutException {
      throw const UpdateException(UpdateFailure.timeout);
    } on UpdateException {
      rethrow;
    } on Object {
      throw const UpdateException(UpdateFailure.offline);
    }
    if (response.statusCode != 200) {
      throw UpdateException(
        response.statusCode == 404
            ? UpdateFailure.unsupported
            : UpdateFailure.http,
        'HTTP ${response.statusCode}',
      );
    }
    try {
      return await readUpdateBody(response, maxBytes).timeout(timeout);
    } on FormatException {
      throw const UpdateException(UpdateFailure.format);
    } on TimeoutException {
      throw const UpdateException(UpdateFailure.timeout);
    } on Object {
      throw const UpdateException(UpdateFailure.offline);
    }
  }
}
