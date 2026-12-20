part of 'share_payload.dart';

/// Returns the protocol version named by an outer marker (`v2:`, `v2=`,
/// `SSB-CHALLENGE-v2:`), or null for a bare token.
int? _tokenVersionPrefix(String token) {
  final trimmed = token.trim();
  final match = RegExp('(?:^|SSB-CHALLENGE-)(v[12])[:=]').firstMatch(trimmed);
  if (match == null) return null;
  return match.group(1) == 'v2' ? 2 : 1;
}

/// Strips a recognised outer marker so the token body can be validated.
String _stripTokenPrefix(String token) {
  final trimmed = token.trim();
  final match = RegExp('^(?:SSB-CHALLENGE-)?v[12][:=]').firstMatch(trimmed);
  return match == null ? trimmed : trimmed.substring(match.end);
}

/// Trims and validates the character layout of a pasted token.
String _normalizeToken(String token) {
  final normalized = _stripTokenPrefix(token);
  if (normalized.isEmpty) {
    throw const SharePayloadException('empty token');
  }
  if (normalized.length > SharePayload.maxTokenLength) {
    throw const SharePayloadException('token too long');
  }
  if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(normalized)) {
    throw const SharePayloadException('invalid token characters');
  }
  return normalized;
}

/// Base64URL-decodes and inflates a token into its JSON bytes.
Uint8List _inflateToken(String normalized) {
  final Uint8List compressed;
  try {
    compressed = base64Url.decode(base64Url.normalize(normalized));
  } on Object catch (_) {
    throw const SharePayloadException('invalid base64url');
  }
  try {
    return const ZLibDecoder().decodeBytes(
      compressed,
      raw: true,
      maxOutputSize: SharePayload.maxJsonBytes,
    );
  } on Object catch (_) {
    throw const SharePayloadException('invalid deflate stream');
  }
}

/// Parses inflated bytes into a JSON object.
Map<String, Object?> _decodeJsonObject(Uint8List jsonBytes) {
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(jsonBytes));
  } on Object catch (_) {
    throw const SharePayloadException('invalid json');
  }
  if (decoded is! Map<String, Object?>) {
    throw const SharePayloadException('payload is not an object');
  }
  return decoded;
}
