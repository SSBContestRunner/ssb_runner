import 'dart:convert';

/// Non-secret identity plus the optional desktop bearer token.
///
/// Recovery codes are never stored in credentials. Malformed JSON, missing
/// fields or unexpected keys are rejected by [tryDecode].
class LeaderboardCredentials {
  const new({required this.playerId, required this.publicId, this.token});

  final String playerId;
  final String publicId;
  final String? token;

  /// Encodes the credentials for OS secure storage.
  String encode() {
    final map = <String, Object?>{
      'playerId': playerId,
      'publicId': publicId,
      if (token != null) 'token': token,
    };
    return jsonEncode(map);
  }

  /// Decodes stored credentials, or returns null when the stored value is
  /// missing required fields, has unknown keys or is not valid JSON.
  static LeaderboardCredentials? tryDecode(String raw) {
    final map = _decodeMap(raw);
    if (map == null) {
      return null;
    }
    return switch ((map['playerId'], map['publicId'], map['token'])) {
      (final String playerId, final String publicId, final String? token)
          when playerId.isNotEmpty &&
              publicId.isNotEmpty &&
              (token == null || token.isNotEmpty) =>
        LeaderboardCredentials(
          playerId: playerId,
          publicId: publicId,
          token: token,
        ),
      _ => null,
    };
  }

  static Map<String, Object?>? _decodeMap(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    if (decoded is! Map<String, Object?>) {
      return null;
    }
    if (decoded.keys.any((key) => !_allowedKeys.contains(key))) {
      return null;
    }
    return decoded;
  }
}

const Set<String> _allowedKeys = <String>{'playerId', 'publicId', 'token'};
