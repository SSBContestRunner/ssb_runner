part of 'share_payload.dart';

/// JSON, token and link encoders of a [SharePayload].
///
/// Every one of them is a pure function of the payload's flat fields, so they
/// live outside the class body to keep the class inside the file limits
/// (docs/design/quality_gates_strict.md §5).
extension SharePayloadEncoding on SharePayload {
  Map<String, Object> toJson() => <String, Object>{
    ..._baseFields(),
    ..._generationFields(),
    ..._scoreFields(),
    ..._timingFields(),
    ..._originFields(),
    ..._presentationFields(),
    ..._challengeFields(),
  };

  /// Unpadded Base64URL token (`v1` value only, no prefix).
  String get token {
    final jsonBytes = utf8.encode(jsonEncode(toJson()));
    final raw = _deflateRaw(jsonBytes);
    return base64Url.encode(raw).replaceAll('=', '');
  }

  String shareUrl({String? baseUrl}) => '${_baseUrl(baseUrl)}/#v1=$token';

  String saveUrl({String? baseUrl}) => '${shareUrl(baseUrl: baseUrl)}&m=save';

  /// Deep link into the desktop web trainer.
  String webChallengeUrl({String? appBaseUrl}) =>
      '${_webBaseUrl(appBaseUrl)}/?challenge=v1:$token';

  /// Text token that the desktop client or the web trainer accepts.
  String get challengeToken => 'SSB-CHALLENGE-v1:$token';

  Map<String, Object> _baseFields() => <String, Object>{
    'v': SharePayload.protocolVersion,
    'c': contestId,
    'm': modeId,
    'd': difficultyId,
    'a': accentId,
    'qs': questionSeed,
    'as': audioSeed,
    'dm': durationMinutes,
  };

  String? get _profileValue =>
      profile == null || profile!.isEmpty ? null : profile;

  Map<String, Object> _generationFields() => <String, Object>{
    'gv': ?generatorVersion,
    'pf': ?_profileValue,
  };

  Map<String, Object> _scoreFields() => <String, Object>{
    'sc': score,
    'q': qsoCount,
    'ok': correctCount,
    'ce': callsignErrors,
    'ee': exchangeErrors,
    if (duplicateCount > 0) 'du': duplicateCount,
  };

  Map<String, Object> _timingFields() => <String, Object>{
    'es': effectiveDurationSeconds,
    if (pauseCount > 0) 'pc': pauseCount,
    if (pausedSeconds > 0) 'ps': pausedSeconds,
    'ts': endedAtUtc.millisecondsSinceEpoch ~/ 1000,
  };

  bool _hasText(String? value) => value != null && value.isNotEmpty;

  Map<String, Object> _originFields() => <String, Object>{
    if (_hasText(callsign)) 'cs': callsign!,
    if (_hasText(appVersion)) 'av': appVersion!,
    if (endReason != null) 'er': endReason!.code,
  };

  Map<String, Object> _presentationFields() => <String, Object>{
    'l': ?languageId,
    'th': ?themeId,
  };

  Map<String, Object> _challengeFields() => <String, Object>{
    if (challengeTarget != null) 'vs': challengeTarget!.toJson(),
  };
}

String _baseUrl(String? override) {
  final raw = (override ?? AppInfo.shareBaseUri).trim().replaceAll(
    RegExp(r'/+$'),
    '',
  );
  return raw.isEmpty ? 'https://s.ssbrunner.com' : raw;
}

String _webBaseUrl(String? override) {
  final raw = (override ?? AppInfo.webBaseUrl).trim().replaceAll(
    RegExp(r'/+$'),
    '',
  );
  return raw.isEmpty ? 'https://app.ssbrunner.com' : raw;
}

/// Raw deflate (RFC 1951) at level 6.
///
/// The public `archive` encoder always writes a zlib wrapper, so the 2-byte
/// header and the 4-byte Adler-32 trailer are removed here. Both the native
/// and web implementations write exactly that layout.
Uint8List _deflateRaw(List<int> jsonBytes) {
  final zlib = const ZLibEncoder().encodeBytes(jsonBytes, level: 6);
  if (zlib.length > 6 &&
      (zlib[0] & 0x0f) == 8 &&
      (zlib[0] * 256 + zlib[1]) % 31 == 0) {
    return Uint8List.sublistView(zlib, 2, zlib.length - 4);
  }
  return zlib;
}
