import 'package:leaderboard_core/src/constants.dart';
import 'package:leaderboard_core/src/generator.dart';
import 'package:leaderboard_core/src/json_helpers.dart';
import 'package:leaderboard_core/src/normalization.dart';

const String kContentLatencyFormat = 'lb.content_latency.v1';
const String kContentLatencySegments = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/';

final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');

/// Source asset fingerprint embedded in a content latency manifest.
class ContentSourceAssets {
  const new({
    required this.digest,
    required this.fileCount,
    required this.byAccent,
  });

  factory fromJson(Map<String, Object?> json) {
    final raw = asJsonMap(json, 'sourceAssets');
    requireExactKeys(raw, const <String>{
      'digest',
      'fileCount',
      'byAccent',
    }, 'sourceAssets');
    final digest = requireJsonString(raw['digest'], 'sourceAssets.digest');
    checkPattern(digest, _hex64, 'sourceAssets.digest');
    final fileCount = requireJsonInt(
      raw['fileCount'],
      'sourceAssets.fileCount',
    );
    if (fileCount < 0) {
      throw const FormatException('sourceAssets.fileCount must be >= 0');
    }
    final byAccentRaw = asJsonMap(raw['byAccent'], 'sourceAssets.byAccent');
    final byAccent = <String, String>{};
    for (final entry in byAccentRaw.entries) {
      final key = entry.key;
      if (key is! String || key.isEmpty) {
        throw const FormatException(
          'sourceAssets.byAccent keys must be strings',
        );
      }
      final value = requireJsonString(
        entry.value,
        'sourceAssets.byAccent.$key',
      );
      checkPattern(value, _hex64, 'sourceAssets.byAccent.$key');
      byAccent[key] = value;
    }
    if (byAccent.isEmpty) {
      throw const FormatException('sourceAssets.byAccent must not be empty');
    }
    return ContentSourceAssets(
      digest: digest,
      fileCount: fileCount,
      byAccent: Map.unmodifiable(byAccent),
    );
  }

  final String digest;
  final int fileCount;
  final Map<String, String> byAccent;

  Map<String, Object?> toJson() => <String, Object?>{
    'digest': digest,
    'fileCount': fileCount,
    'byAccent': byAccent,
  };
}

/// Deterministic latency floors plus per-contest exchange audio widths.
class ContentLatencyFormula {
  const new({
    required this.answerFloorMs,
    required this.serveFloorMs,
    required this.exchangeAudioWidths,
  });

  factory fromJson(Map<String, Object?> json) {
    final raw = asJsonMap(json, 'formula');
    requireExactKeys(raw, const <String>{
      'answerFloorMs',
      'serveFloorMs',
      'exchangeAudioWidths',
    }, 'formula');
    final answerFloorMs = requireJsonInt(
      raw['answerFloorMs'],
      'formula.answerFloorMs',
    );
    final serveFloorMs = requireJsonInt(
      raw['serveFloorMs'],
      'formula.serveFloorMs',
    );
    if (answerFloorMs < 0 || serveFloorMs <= answerFloorMs) {
      throw const FormatException(
        'formula requires 0 <= answerFloorMs < serveFloorMs',
      );
    }
    final widthsRaw = asJsonMap(
      raw['exchangeAudioWidths'],
      'formula.exchangeAudioWidths',
    );
    final widths = <String, int>{};
    for (final entry in widthsRaw.entries) {
      final key = entry.key;
      if (key is! String || key.isEmpty) {
        throw const FormatException(
          'formula.exchangeAudioWidths keys must be strings',
        );
      }
      final value = requireJsonInt(
        entry.value,
        'formula.exchangeAudioWidths.$key',
      );
      if (value < 1) {
        throw const FormatException(
          'formula.exchangeAudioWidths values must be >= 1',
        );
      }
      widths[key] = value;
    }
    if (!widths.containsKey(kContestId)) {
      throw const FormatException(
        'formula.exchangeAudioWidths must define $kContestId',
      );
    }
    return ContentLatencyFormula(
      answerFloorMs: answerFloorMs,
      serveFloorMs: serveFloorMs,
      exchangeAudioWidths: Map.unmodifiable(widths),
    );
  }

  final int answerFloorMs;
  final int serveFloorMs;
  final Map<String, int> exchangeAudioWidths;

  Map<String, Object?> toJson() => <String, Object?>{
    'answerFloorMs': answerFloorMs,
    'serveFloorMs': serveFloorMs,
    'exchangeAudioWidths': exchangeAudioWidths,
  };
}

/// Resolved latencies plus the two audio baseline sums.
class ContentLatencyResolution {
  const new({
    required this.minServeMs,
    required this.minAnswerMs,
    required this.callsignAudioMs,
    required this.exchangeAudioMs,
  });

  final int minServeMs;
  final int minAnswerMs;
  final int callsignAudioMs;
  final int exchangeAudioMs;
}

/// Versioned compact content latency manifest (C9).
///
/// The table is clip-based, not per-callsign: each spoken segment (letters
/// A-Z, digits 0-9 and `/`) stores the infimum clip duration in integer
/// milliseconds across all allowed accents, phonic modes and the maximum
/// allowed playback speed. The resolver sums those clips for any normalized
/// `(callsign, exchange)` and adds the documented deterministic floors:
/// `minAnswerMs = clips + answerFloorMs`, `minServeMs = clips + serveFloorMs`
/// with `serveFloorMs > answerFloorMs`, so `0 <= minAnswerMs < minServeMs`
/// holds for every question.
class ContentLatencyManifest {
  new({
    required this.contentVersion,
    required List<String> allowedAccents,
    required List<num> allowedSpeeds,
    required this.maxSpeed,
    required this.sourceAssets,
    required Map<String, int> segments,
    required this.formula,
    this.format = kContentLatencyFormat,
    this.unit = 'ms',
  }) : allowedAccents = List.unmodifiable(allowedAccents),
       allowedSpeeds = List.unmodifiable(allowedSpeeds),
       segments = Map.unmodifiable(segments) {
    _validate();
  }

  factory fromJson(Map<String, Object?> json) {
    final raw = asJsonMap(json, 'contentLatency');
    requireExactKeys(raw, const <String>{
      'format',
      'contentVersion',
      'unit',
      'allowedAccents',
      'allowedSpeeds',
      'maxSpeed',
      'sourceAssets',
      'segments',
      'formula',
    }, 'contentLatency');
    final accentsRaw = asJsonList(raw['allowedAccents'], 'allowedAccents');
    final accents = <String>[];
    for (final accent in accentsRaw) {
      final value = requireNonEmptyString(accent, 'allowedAccents entry');
      accents.add(value);
    }
    final speedsRaw = asJsonList(raw['allowedSpeeds'], 'allowedSpeeds');
    final speeds = <num>[];
    for (final speed in speedsRaw) {
      if (speed is! num || speed <= 0) {
        throw const FormatException(
          'allowedSpeeds entries must be numbers > 0',
        );
      }
      speeds.add(speed);
    }
    final maxSpeedRaw = raw['maxSpeed'];
    if (maxSpeedRaw is! num) {
      throw const FormatException('maxSpeed must be a number');
    }
    final segmentsRaw = asJsonMap(raw['segments'], 'segments');
    final segments = <String, int>{};
    for (final entry in segmentsRaw.entries) {
      final key = entry.key;
      if (key is! String || key.isEmpty) {
        throw const FormatException('segment tokens must be non-empty strings');
      }
      final value = requireJsonInt(entry.value, 'segments[$key]');
      if (value < 0) {
        throw FormatException('segments[$key] must be >= 0');
      }
      segments[key] = value;
    }
    return ContentLatencyManifest(
      format: requireJsonString(raw['format'], 'format'),
      contentVersion: requireNonEmptyString(
        raw['contentVersion'],
        'contentVersion',
      ),
      unit: requireJsonString(raw['unit'], 'unit'),
      allowedAccents: accents,
      allowedSpeeds: speeds,
      maxSpeed: maxSpeedRaw.toDouble(),
      sourceAssets: ContentSourceAssets.fromJson(
        requireStringKeyedMap(raw['sourceAssets'], 'sourceAssets'),
      ),
      segments: segments,
      formula: ContentLatencyFormula.fromJson(
        requireStringKeyedMap(raw['formula'], 'formula'),
      ),
    );
  }

  final String format;
  final String contentVersion;
  final String unit;
  final List<String> allowedAccents;
  final List<num> allowedSpeeds;
  final double maxSpeed;
  final ContentSourceAssets sourceAssets;
  final Map<String, int> segments;
  final ContentLatencyFormula formula;

  Map<String, Object?> toJson() => <String, Object?>{
    'format': format,
    'contentVersion': contentVersion,
    'unit': unit,
    'allowedAccents': allowedAccents,
    'allowedSpeeds': allowedSpeeds,
    'maxSpeed': maxSpeed,
    'sourceAssets': sourceAssets.toJson(),
    'segments': segments,
    'formula': formula.toJson(),
  };

  /// Resolves `(minServeMs, minAnswerMs)` and both audio baselines for
  /// [callsign] and [exchange].
  ///
  /// Raw inputs are normalized first; invalid callsign/exchange strings or an
  /// unsupported [contestId] throw [FormatException]. Every returned
  /// [ContentLatencyResolution.minAnswerMs] is strictly smaller than
  /// [ContentLatencyResolution.minServeMs].
  ContentLatencyResolution resolve({
    required String callsign,
    required String exchange,
    String contestId = kContestId,
  }) {
    final normalizedCallsign = normalizeCallsign(callsign);
    if (normalizedCallsign == null) {
      throw FormatException('invalid callsign for latency lookup: $callsign');
    }
    final normalizedExchange = normalizeExchange(exchange, contestId);
    if (normalizedExchange == null) {
      throw FormatException(
        'invalid exchange for latency lookup: $exchange ($contestId)',
      );
    }
    final callsignAudioMs = _callsignAudioMs(normalizedCallsign);
    final exchangeAudioMs = _exchangeAudioMs(normalizedExchange, contestId);
    final clipsMs = callsignAudioMs + exchangeAudioMs;
    final minAnswerMs = clipsMs + formula.answerFloorMs;
    final minServeMs = clipsMs + formula.serveFloorMs;
    if (minAnswerMs < 0 ||
        minAnswerMs >= minServeMs ||
        minServeMs > kMaxLatencyMs) {
      throw StateError(
        'latency formula violated the pack invariant for $normalizedCallsign: '
        'minAnswerMs=$minAnswerMs minServeMs=$minServeMs',
      );
    }
    return ContentLatencyResolution(
      minServeMs: minServeMs,
      minAnswerMs: minAnswerMs,
      callsignAudioMs: callsignAudioMs,
      exchangeAudioMs: exchangeAudioMs,
    );
  }

  /// Minimum time between serving this question and advancing past it.
  int minServeMs({
    required String callsign,
    required String exchange,
    String contestId = kContestId,
  }) => resolve(
    callsign: callsign,
    exchange: exchange,
    contestId: contestId,
  ).minServeMs;

  /// Minimum time between serving this question and answering it.
  int minAnswerMs({
    required String callsign,
    required String exchange,
    String contestId = kContestId,
  }) => resolve(
    callsign: callsign,
    exchange: exchange,
    contestId: contestId,
  ).minAnswerMs;

  int _callsignAudioMs(String normalizedCallsign) {
    var total = 0;
    for (final rune in normalizedCallsign.runes) {
      final token = String.fromCharCode(rune);
      total += _segmentMs(token);
    }
    return total;
  }

  int _exchangeAudioMs(String normalizedExchange, String contestId) {
    final width = formula.exchangeAudioWidths[contestId];
    if (width == null) {
      throw FormatException(
        'unsupported contestId for audio width: $contestId',
      );
    }
    final spoken = normalizedExchange.length >= width
        ? normalizedExchange
        : normalizedExchange.padLeft(width, '0');
    var total = 0;
    for (final rune in spoken.runes) {
      total += _segmentMs(String.fromCharCode(rune));
    }
    return total;
  }

  int _segmentMs(String token) {
    final duration = segments[token];
    if (duration == null) {
      throw FormatException(
        'missing audio segment in latency manifest: $token',
      );
    }
    return duration;
  }

  void _validate() {
    if (format != kContentLatencyFormat) {
      throw FormatException('unsupported content latency format: $format');
    }
    if (contentVersion.isEmpty) {
      throw const FormatException('contentVersion must not be empty');
    }
    if (unit != 'ms') {
      throw FormatException('unsupported content latency unit: $unit');
    }
    if (allowedAccents.isEmpty) {
      throw const FormatException('allowedAccents must not be empty');
    }
    if (allowedSpeeds.isEmpty || allowedSpeeds.any((value) => value <= 0)) {
      throw const FormatException('allowedSpeeds must be positive numbers');
    }
    final maxAllowed = allowedSpeeds
        .map((value) => value.toDouble())
        .reduce((a, b) => a > b ? a : b);
    if ((maxSpeed - maxAllowed).abs() > 1e-9) {
      throw const FormatException('maxSpeed must equal the largest speed');
    }
    for (final token in kContentLatencySegments.split('')) {
      if (!segments.containsKey(token)) {
        throw FormatException('segments is missing required token "$token"');
      }
    }
  }
}

/// Adapter turning a [ContentLatencyManifest] into a [LatencyResolver].
LatencyResolver contentLatencyResolver(ContentLatencyManifest manifest) {
  return ({
    required String callsign,
    required String exchange,
    required String contestId,
  }) {
    final resolved = manifest.resolve(
      callsign: callsign,
      exchange: exchange,
      contestId: contestId,
    );
    return (minServeMs: resolved.minServeMs, minAnswerMs: resolved.minAnswerMs);
  };
}
