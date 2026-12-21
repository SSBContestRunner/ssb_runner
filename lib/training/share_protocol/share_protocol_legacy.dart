import 'package:ssb_runner/training/share_protocol/share_json_node.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_limits.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';

const List<String> _retiredIds = <String>['practice/1'];
const Map<String, String> _reasons = <String, String>{
  'legacy_missing': 'legacy_missing',
  'retired': 'retired',
  'malformed': 'missing',
  'conflict': 'marker',
};

/// Reads historical v1/v2 root objects into a read-only view.
abstract final class ShareLegacyAdapter {
  /// Builds a legacy result from a parsed raw JSON root.
  static ShareProtocolResult fromRaw(
    Map<String, Object?> raw, {
    String? markerVersion,
    String? behaviorId,
  }) {
    final result = ShareProtocolResult()
      ..format = 'legacy'
      ..token = null;
    final legacy = ShareLegacyMessage()..raw = raw;
    result.legacy = legacy;
    final rootVersion = raw['v'];
    final version = rootVersion is int ? rootVersion : 0;
    legacy
      ..version = version
      ..format = version == 2 ? 'v2' : 'v1';
    final hasE = raw.containsKey('e');
    final markerConflict = _markerConflict(markerVersion, rootVersion, hasE);
    if (markerConflict) {
      _fillConflict(result, legacy);
      return result;
    }
    legacy.missing = _missingFor(raw);
    final hasGv = raw.containsKey('gv');
    final hasPf = raw.containsKey('pf');
    if (hasE) {
      _fillConflict(result, legacy);
      return result;
    }
    if (hasGv && (!hasPf || raw['gv'] != 1)) {
      legacy
        ..conclusion = 'malformed'
        ..readable = true
        ..executable = false;
      _finish(result, legacy, <String>['d', 's', 'c']);
      return result;
    }
    if (hasGv && behaviorId != null && _retiredIds.contains(behaviorId)) {
      legacy
        ..conclusion = 'retired'
        ..readable = true
        ..executable = false;
      _finish(result, legacy, <String>['d', 's', 'c']);
      return result;
    }
    legacy
      ..conclusion = 'legacy_missing'
      ..readable = true
      ..executable = false;
    _finish(result, legacy, <String>['d', 's', 'c']);
    return result;
  }

  static bool _markerConflict(
    String? markerVersion,
    Object? rootVersion,
    bool hasE,
  ) {
    if (hasE && rootVersion != null) return true;
    if (markerVersion == null) return false;
    final expected = markerVersion == 'v2' ? 2 : 1;
    return rootVersion != expected;
  }

  static List<String> _missingFor(Map<String, Object?> raw) {
    return <String>[
      if (!raw.containsKey('gv')) 'gv',
      if (!raw.containsKey('pf')) 'pf',
      'ph',
    ];
  }

  static void _fillConflict(
    ShareProtocolResult result,
    ShareLegacyMessage legacy,
  ) {
    legacy
      ..conclusion = 'conflict'
      ..readable = false
      ..executable = false
      ..missing = <String>['ph'];
    _finish(result, legacy, ShareProtocolLimits.operationKeys, forward: false);
  }

  static void _finish(
    ShareProtocolResult result,
    ShareLegacyMessage legacy,
    List<String> affected, {
    bool forward = true,
  }) {
    final reason = _reasons[legacy.conclusion] ?? legacy.conclusion;
    final diag = ShareProtocolDiagnostic('/', reason, affected)
      ..invalidates = legacy.conclusion == 'conflict'
      ..supportImpact = false;
    if (reason == 'missing') diag.field = 'pf';
    result
      ..diagnostics = <ShareProtocolDiagnostic>[diag]
      ..summary = legacy.conclusion == 'conflict' ? 'invalid' : 'supported'
      ..validity = legacy.conclusion == 'conflict' ? 'invalid' : 'verified'
      ..support = 'full'
      ..canForward = forward && legacy.readable
      ..display = _displayFor(legacy.raw)
      ..operations = <String, String>{
        'view': legacy.readable
            ? ShareProtocolLimits.available
            : ShareProtocolLimits.dataError,
        'forward': forward && legacy.readable
            ? ShareProtocolLimits.available
            : ShareProtocolLimits.notApplicable,
        'savePoster': legacy.readable
            ? ShareProtocolLimits.available
            : ShareProtocolLimits.notApplicable,
        'd': _opFor(legacy.conclusion),
        's': _opFor(legacy.conclusion),
        'c': _opFor(legacy.conclusion),
      };
  }

  static String _opFor(String conclusion) {
    if (conclusion == 'legacy_missing') {
      return ShareProtocolLimits.legacyMissing;
    }
    if (conclusion == 'retired') return ShareProtocolLimits.retired;
    return ShareProtocolLimits.dataError;
  }

  static Map<String, Object?> _displayFor(Map<String, Object?> raw) {
    final out = <String, Object?>{};
    _copy(raw, out, 'sc', 'targetScore');
    if (raw['sc'] is int) out['nextChallengeTargetScore'] = raw['sc'];
    _copy(raw, out, 'q', 'qso');
    _copy(raw, out, 'ok', 'correct');
    _copy(raw, out, 'es', 'elapsedSeconds');
    if (raw['cs'] is String) {
      out['operatorCallsign'] = raw['cs'];
      out['hasOperator'] = true;
    } else {
      out['hasOperator'] = false;
    }
    out['hasResult'] = raw.containsKey('sc') || raw.containsKey('q');
    out['hasVersus'] = raw.containsKey('vs');
    return out;
  }

  static void _copy(
    Map<String, Object?> raw,
    Map<String, Object?> out,
    String key,
    String label,
  ) {
    final value = raw[key];
    if (value is int) out[label] = value;
  }
}

/// Converts a strict JSON node tree to plain Dart values.
Map<String, Object?> shareRawFromJsonNode(ShareJsonNode node) {
  return _rawValue(node)! as Map<String, Object?>;
}

Object? _rawValue(ShareJsonNode node) {
  return switch (node.kind) {
    ShareJsonKind.object => <String, Object?>{
      for (final entry in node.entries) entry.key: _rawValue(entry.value),
    },
    ShareJsonKind.array => node.items.map(_rawValue).toList(growable: false),
    ShareJsonKind.string => node.stringValue,
    ShareJsonKind.number => node.intValue ?? node.rawNumber,
    ShareJsonKind.boolValue => node.boolValue,
    ShareJsonKind.nullValue => null,
  };
}

/// Checks whether a raw legacy object references a retired behavior ID.
bool isRetiredLegacyBehavior(String? behaviorId) {
  return behaviorId != null && _retiredIds.contains(behaviorId);
}
