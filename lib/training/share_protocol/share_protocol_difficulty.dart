import 'package:ssb_runner/training/share_protocol/share_json_node.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_context.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_fingerprint.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_schema.dart';

const List<String> _officialPresets = <String>[
  'beginner',
  'standard',
  'advanced',
];
const Set<String> _customFields = <String>{
  'src',
  'fp',
  'speed',
  'snr',
  'comp',
  'hiss',
  'clip',
  'hints',
  'stations',
  'overlap',
  'letters',
  'floor',
};
const Set<String> _pileupFields = <String>{
  'stations',
  'overlap',
  'letters',
  'floor',
};
const List<String> _behaviourKeys = <String>[
  'schema',
  'map',
  'dsp',
  'rng',
  'bed',
  'time',
];

/// Validates the difficulty element and verifies its custom fingerprint.
abstract final class ShareDifficultyValidator {
  /// Validates `d` data fields after the generic field reader ran.
  static void apply(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode node,
    Map<String, Object?> data,
  ) {
    _DifficultyState(ctx, element, node, data).run();
  }

  /// Verifies the custom fingerprint after child effects are parsed.
  static void verifyFingerprint(
    ShareReadContext ctx,
    ShareProtocolElement element,
  ) {
    if (element.data['id'] != 'custom') return;
    if (ctx.hasUnknownEffect) return;
    if (element.diagnostics.any((diag) => diag.invalidates)) return;
    final reported = element.data['fp'];
    if (reported is! String) return;
    final computed = ShareDifficultyFingerprint.compute(element);
    if (computed == null || computed == reported) return;
    final diag = ShareProtocolDiagnostic(
      '${element.path}/d/fp',
      'fingerprint',
      <String>['d', 's', 'c'],
    )..invalidates = true;
    ctx.addDiag(diag, element);
  }
}

class _DifficultyState {
  new(this.ctx, this.element, this.node, this.data);

  final ShareReadContext ctx;
  final ShareProtocolElement element;
  final ShareJsonNode node;
  final Map<String, Object?> data;

  String get _id => data['id'] is String ? data['id']! as String : '';
  String get _mode => data['m'] is String ? data['m']! as String : '';

  void run() {
    _checkIdentity();
    _readBehaviour();
    _checkConditionalPresence();
    _checkForbiddenFields();
    _checkLetters();
    _checkFingerprintFormat();
  }

  void _checkIdentity() {
    final id = data['id'];
    if (id is String && id != 'custom' && !_officialPresets.contains(id)) {
      _unknown('id', id, '${element.path}/d/id');
      data.remove('id');
    }
    final m = data['m'];
    final modes = _strings(ShareProtocolSchema.domain['modes']);
    if (m is String && !modes.contains(m)) {
      _unknown('m', m, '${element.path}/d/m');
      data.remove('m');
    }
    final pv = data['pv'];
    if (pv is int && pv != 1) {
      _unknown('pv', pv, '${element.path}/d/pv');
      data.remove('pv');
    }
    if (_id == 'custom') {
      final src = data['src'];
      if (src is String && !_officialPresets.contains(src)) {
        _unknown('src', src, '${element.path}/d/src');
        data.remove('src');
      }
      if (src is String && _officialPresets.contains(src)) {
        // keep source preset id
      }
    }
  }

  void _readBehaviour() {
    final bNode = node.field('b');
    if (bNode == null || bNode.kind != ShareJsonKind.object) return;
    final parsed = <String, Object?>{};
    for (final entry in bNode.entries) {
      final key = entry.key;
      final path = '${element.path}/d/b/$key';
      if (!_behaviourKeys.contains(key)) {
        _unknownAt(path, key);
        continue;
      }
      if (ctx.lexerPaths.contains(path)) continue;
      final value = entry.value;
      if (value.kind != ShareJsonKind.number || value.intValue == null) {
        if (value.kind != ShareJsonKind.number) _malformedAt(path, key);
        continue;
      }
      _readBehaviourValue(key, value.intValue!, path, parsed);
    }
    for (final key in _behaviourKeys) {
      if (key == 'time' && _mode != 'pileup') continue;
      if (bNode.field(key) == null) {
        _missing('b.$key');
      }
    }
    data['b'] = parsed;
  }

  void _readBehaviourValue(
    String key,
    int value,
    String path,
    Map<String, Object?> parsed,
  ) {
    final versions = ShareProtocolSchema.difficultyVersions;
    final int expected;
    if (key == 'rng') {
      final custom = versions['rngCustom'] is int
          ? versions['rngCustom']! as int
          : 2;
      final official = versions['rngOfficial'] is int
          ? versions['rngOfficial']! as int
          : 1;
      if (value != custom && value != official) {
        _unknownAtValue(path, value);
        return;
      }
      final want = _id == 'custom' ? custom : official;
      if (value != want) {
        final diag =
            ShareProtocolDiagnostic(path, 'conflict', <String>['d', 's', 'c'])
              ..field = 'rng'
              ..invalidates = false
              ..supportImpact = true;
        ctx.addDiag(diag, element);
        return;
      }
      parsed[key] = value;
      return;
    }
    expected = versions[key] is int ? versions[key]! as int : 1;
    if (value != expected) {
      _unknownAtValue(path, value);
      return;
    }
    parsed[key] = value;
  }

  void _checkConditionalPresence() {
    if (node.field('b') != null && data['b'] is! Map<String, Object?>) {
      // Non-object/malformed b was already diagnosed by the field reader.
    }
    if (_id == 'custom') {
      final required = <String>{..._customFields};
      if (_mode != 'pileup') required.removeAll(_pileupFields);
      if (_mode == 'pileup') required.addAll(_pileupFields);
      for (final key in required) {
        if (node.field(key) == null) _missing(key);
      }
      return;
    }
    if (_mode != 'pileup') {
      for (final key in _pileupFields) {
        if (node.field(key) != null) _conflictField(key);
      }
    }
  }

  void _checkForbiddenFields() {
    if (_id == 'custom' || _id.isEmpty) return;
    for (final key in _customFields) {
      if (node.field(key) != null) _conflictField(key);
    }
  }

  void _checkLetters() {
    final letters = data['letters'];
    if (letters is! int) return;
    if (letters == 20 || letters == 30 || letters == 40) return;
    final diag =
        ShareProtocolDiagnostic('${element.path}/d/letters', 'range', <String>[
            'd',
            's',
            'c',
          ])
          ..field = 'letters'
          ..value = letters
          ..invalidates = true;
    ctx.addDiag(diag, element);
    data.remove('letters');
  }

  void _checkFingerprintFormat() {
    final fp = data['fp'];
    if (fp is! String) return;
    if (RegExp(r'^[0-9a-f]{64}$').hasMatch(fp)) return;
    _malformedAt('${element.path}/d/fp', 'fp');
    data.remove('fp');
  }

  void _missing(String field) {
    final diag =
        ShareProtocolDiagnostic(element.path, 'missing', <String>[
            'd',
            's',
            'c',
          ])
          ..field = field
          ..invalidates = true;
    ctx.addDiag(diag, element);
  }

  void _conflictField(String key) {
    final diag =
        ShareProtocolDiagnostic('${element.path}/d/$key', 'conflict', <String>[
            'd',
            's',
            'c',
          ])
          ..field = key
          ..invalidates = false
          ..supportImpact = true;
    ctx.addDiag(diag, element);
    data.remove(key);
  }

  void _unknown(String key, Object value, String path) {
    final diag =
        ShareProtocolDiagnostic(path, 'unknown_value', <String>['d', 's', 'c'])
          ..value = value
          ..invalidates = false
          ..supportImpact = true;
    ctx.addDiag(diag, element);
  }

  void _unknownAt(String path, String key) {
    final diag =
        ShareProtocolDiagnostic(path, 'unknown_value', <String>['d', 's', 'c'])
          ..key = key
          ..invalidates = false
          ..supportImpact = true;
    ctx.addDiag(diag, element);
  }

  void _unknownAtValue(String path, int value) {
    final diag =
        ShareProtocolDiagnostic(path, 'unknown_value', <String>['d', 's', 'c'])
          ..value = value
          ..invalidates = false
          ..supportImpact = true;
    ctx.addDiag(diag, element);
  }

  void _malformedAt(String path, String field) {
    final diag =
        ShareProtocolDiagnostic(path, 'malformed', <String>['d', 's', 'c'])
          ..field = field
          ..invalidates = true;
    ctx.addDiag(diag, element);
  }
}

List<String> _strings(Object? raw) {
  if (raw is! List<Object?>) return const <String>[];
  return raw.whereType<String>().toList(growable: false);
}
