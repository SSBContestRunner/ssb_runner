import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'share_protocol_limits.dart';
import 'share_protocol_models.dart';

/// Fatal envelope error produced while decoding a share token.
class ShareProtocolEnvelopeException implements Exception {
  ShareProtocolEnvelopeException(this.reason, [this.path = '/']);

  /// `envelope` or `limit`.
  final String reason;

  /// Pointer path of the failure.
  final String path;

  @override
  String toString() => 'ShareProtocolEnvelopeException($reason, $path)';
}

/// Successfully inflated and UTF-8 decoded token payload.
class ShareProtocolEnvelope {
  ShareProtocolEnvelope(this.rawJson, this.bytes);

  /// JSON text ready for the strict lexer.
  final String rawJson;

  /// Number of decompressed JSON bytes.
  final int bytes;
}

class _InflateTooLarge implements Exception {
  const _InflateTooLarge();
}

class _BoundedOutput extends OutputMemoryStream {
  _BoundedOutput(this.limit) : super(size: limit);

  final int limit;

  void _check(int extra) {
    if (length + extra > limit) throw const _InflateTooLarge();
  }

  @override
  void writeByte(int value) {
    _check(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _check(length ?? bytes.length);
    super.writeBytes(bytes, length: length);
  }

  @override
  void writeStream(InputStream stream) {
    _check(stream.length);
    super.writeStream(stream);
  }

  @override
  void writeBackReference(int distance, int count) {
    _check(count);
    super.writeBackReference(distance, count);
  }
}

/// Strict base64url + raw DEFLATE + UTF-8 token decoder.
abstract final class ShareProtocolCodec {
  static final RegExp _tokenPattern = RegExp(r'^[A-Za-z0-9_-]+$');
  static final RegExp _canonicalBase64 = RegExp(r'^[A-Za-z0-9_-]+$');

  /// Decodes one token with canonical base64url and exact deflate end.
  static ShareProtocolEnvelope decodeToken(String token) {
    if (token.length > ShareProtocolLimits.tokenAsciiChars) {
      throw ShareProtocolEnvelopeException('limit');
    }
    if (token.isEmpty || !_tokenPattern.hasMatch(token)) {
      throw ShareProtocolEnvelopeException('envelope');
    }
    final bytes = _decodeBase64Url(token);
    final inflated = _inflate(bytes);
    final rawJson = _decodeUtf8(inflated);
    return ShareProtocolEnvelope(rawJson, inflated.length);
  }

  /// Checks whether a token of [tokenChars] characters fits [carrier].
  static ShareProtocolCarrierVerdict checkCarrier(
    String carrier,
    int tokenChars,
  ) {
    final limit = switch (carrier) {
      'saveQr' => ShareProtocolLimits.saveQrTokenMax,
      'posterQr' => ShareProtocolLimits.posterQrTokenMax,
      'textLink' => ShareProtocolLimits.textLinkTokenMax,
      _ => 0,
    };
    return ShareProtocolCarrierVerdict(carrier, limit, tokenChars);
  }

  static Uint8List _decodeBase64Url(String token) {
    if (token.length % 4 == 1) {
      throw ShareProtocolEnvelopeException('envelope');
    }
    final padding = '=' * ((4 - token.length % 4) % 4);
    final Uint8List bytes;
    try {
      bytes = base64Url.decode(token + padding);
    } on FormatException {
      throw ShareProtocolEnvelopeException('envelope');
    }
    final canonical = base64Url.encode(bytes).replaceAll('=', '');
    if (canonical != token || !_canonicalBase64.hasMatch(token)) {
      throw ShareProtocolEnvelopeException('envelope');
    }
    return bytes;
  }

  static Uint8List _inflate(Uint8List bytes) {
    final input = InputMemoryStream(bytes);
    final output = _BoundedOutput(ShareProtocolLimits.jsonUtf8Bytes);
    try {
      final inflate = Inflate.stream(
        input,
        output: output,
        throwOnError: true,
      );
      if (!inflate.isFinished || !input.isEOS) {
        throw ShareProtocolEnvelopeException('envelope');
      }
    } on _InflateTooLarge {
      throw ShareProtocolEnvelopeException('limit');
    } on ShareProtocolEnvelopeException {
      rethrow;
    } catch (_) {
      throw ShareProtocolEnvelopeException('envelope');
    }
    return output.getBytes();
  }

  static String _decodeUtf8(Uint8List bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      throw ShareProtocolEnvelopeException('envelope');
    }
    try {
      return utf8.decode(bytes, allowMalformed: false);
    } on FormatException {
      throw ShareProtocolEnvelopeException('envelope');
    }
  }
}
