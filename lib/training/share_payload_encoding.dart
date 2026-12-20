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

  String get _marker => 'v$version';

  String shareUrl({String? baseUrl}) => '${_baseUrl(baseUrl)}/#$_marker=$token';

  String saveUrl({String? baseUrl}) => '${shareUrl(baseUrl: baseUrl)}&m=save';

  /// Deep link into the desktop web trainer.
  String webChallengeUrl({String? appBaseUrl}) =>
      '${_webBaseUrl(appBaseUrl)}/?challenge=$_marker:$token';

  /// Text token that the desktop client or the web trainer accepts.
  String get challengeToken => 'SSB-CHALLENGE-$_marker:$token';

  Map<String, Object> _baseFields() => <String, Object>{
    'v': version,
    'c': contestId,
    'm': modeId,
    'd': difficultyId,
    'a': accentId,
    'qs': questionSeed,
    'as': audioSeed,
    'dm': durationMinutes,
    ..._difficultyFields(),
  };

  /// `v2` carries the full effective configuration; disabled tiers stay in the
  /// config record but other modes' drafts are never included.
  Map<String, Object> _difficultyFields() {
    if (version != SharePayload.v2ProtocolVersion) return const {};
    final snapshot = difficultySnapshot!;
    return <String, Object>{
      'df': encodeDifficultyConfig(snapshot.config),
      'fp': snapshot.fingerprint,
      'mv': DifficultyMapping.version,
      'tv': DifficultyVersions.timingAlgorithm,
    };
  }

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

/// The contest identity a share payload carries.
///
/// The payload stores no contest name: the decoder resolves it from the
/// registry, so renaming a contest keeps previously shared tokens decodable.
class ShareSession {
  const new({
    required this.contestId,
    required this.modeId,
    required this.difficultyId,
    this.difficultySnapshot,
  });

  final String contestId;
  final String modeId;
  final String difficultyId;

  /// Present on `v2` payloads; `v1` links only carry an official preset id.
  final DifficultySnapshot? difficultySnapshot;
}

/// The presentation settings and privacy switches used to build a payload.
class SharePreferences {
  const new({
    required this.languageId,
    required this.themeId,
    required this.includeCallsign,
    required this.includeChallengeTarget,
  });

  final String languageId;
  final String themeId;

  /// Whether the operator's station callsign is embedded in the payload.
  final bool includeCallsign;

  /// Whether the opponent snapshot of a challenge run is embedded.
  final bool includeChallengeTarget;
}

/// The display settings a payload carries, so a shared report renders the same
/// way on the receiving device.
class SharePresentation {
  const new({this.languageId, this.themeId});

  final String? languageId;
  final String? themeId;
}

/// When the shared run ended, and how long it stayed paused.
class ShareTiming {
  const new({
    required this.endedAtUtc,
    this.pauseCount = 0,
    this.pausedSeconds = 0,
  });

  final DateTime endedAtUtc;
  final int pauseCount;
  final int pausedSeconds;
}

/// The numbers of the shared run: tally, effective time and opponent snapshot.
class ShareResult {
  const new({
    required this.tally,
    required this.effectiveDurationSeconds,
    required this.timing,
    this.challengeTarget,
  });

  final TrainingRunTally tally;
  final int effectiveDurationSeconds;
  final ShareTiming timing;
  final ChallengeTarget? challengeTarget;
}

/// Where a payload came from: station, app version, end reason and display.
class ShareOrigin {
  const new({
    required this.presentation,
    this.callsign,
    this.appVersion,
    this.endReason,
  });

  final String? callsign;
  final String? appVersion;
  final ShareEndReason? endReason;
  final SharePresentation presentation;
}
