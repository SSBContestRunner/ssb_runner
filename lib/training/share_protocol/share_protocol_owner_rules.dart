import 'package:ssb_runner/training/share_protocol/share_json_node.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_context.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_difficulty.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_schema.dart';

List<String> _domainList(Object? raw) {
  if (raw is! List<Object?>) return <String>[];
  return raw.whereType<String>().toList(growable: false);
}

/// Owner-specific semantic rules beyond static field metadata.
abstract final class ShareOwnerRules {
  /// Applies semantic validation for `element.typeId`.
  static void apply(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode node,
    Map<String, Object?> data,
  ) {
    switch (element.typeId) {
      case 'r':
        _result(ctx, element, data);
      case 's':
        _config(ctx, element, data);
      case 'c':
        _challenge(ctx, element, data);
      case 'v':
        _versus(ctx, element, data);
      case 'o':
        _operator(ctx, element, data);
      case 'p':
        _presentation(ctx, element, node, data);
      case 'd':
        ShareDifficultyValidator.apply(ctx, element, node, data);
      default:
        _effect(ctx, element, data);
    }
  }

  static void _result(
    ShareReadContext ctx,
    ShareProtocolElement element,
    Map<String, Object?> data,
  ) {
    _dropInvalidString(ctx, element, data, 'av', _printablePattern);
    final er = data['er'];
    if (er is String && !const <String>{'t', 's', 'e', 'r'}.contains(er)) {
      data.remove('er');
    }
    for (final key in const <String>['du', 'pc', 'ps']) {
      data.putIfAbsent(key, () => 0);
    }
  }

  static void _config(
    ShareReadContext ctx,
    ShareProtocolElement element,
    Map<String, Object?> data,
  ) {
    final domain = ShareProtocolSchema.domain;
    _checkEnum(ctx, element, data, 'c', _domainList(domain['contests']));
    _checkEnum(ctx, element, data, 'm', _domainList(domain['modes']));
    final accents = domain['accents'];
    final accentIds = <String>[];
    if (accents is List<Object?>) {
      for (final item in accents) {
        if (item is Map<String, Object?> && item['id'] is String) {
          accentIds.add(item['id']! as String);
        }
      }
    }
    _checkEnum(ctx, element, data, 'a', accentIds);
    _checkEnum(ctx, element, data, 'ph', _domainList(domain['phonics']));
  }

  static void _challenge(
    ShareReadContext ctx,
    ShareProtocolElement element,
    Map<String, Object?> data,
  ) {
    final gv = data['gv'];
    if (gv is int && !ctx.environment.supportedGenerators.contains(gv)) {
      _unknownValue(ctx, element, data, 'gv', gv, ctx.necessaryOps('c'));
    }
    final pf = data['pf'];
    if (pf is String) {
      if (!ctx.environment.supportedProfiles.contains(pf)) {
        _unknownValue(ctx, element, data, 'pf', pf, ctx.necessaryOps('c'));
      }
    }
    for (final key in const <String>['pool', 'audio', 'rules']) {
      final id = data[key];
      if (id is! String) continue;
      if (!ctx.environment.supportsResource(key, id)) {
        _missingResource(ctx, element, data, key, id);
      }
    }
  }

  static void _versus(
    ShareReadContext ctx,
    ShareProtocolElement element,
    Map<String, Object?> data,
  ) {
    final cs = data['cs'];
    if (cs is String && !_callsignPattern.hasMatch(cs)) {
      _dropMalformed(ctx, element, data, 'cs', _viewOps);
    }
    _dropInvalidString(ctx, element, data, 'av', _printablePattern);
  }

  static void _operator(
    ShareReadContext ctx,
    ShareProtocolElement element,
    Map<String, Object?> data,
  ) {
    final cs = data['cs'];
    if (cs is String && !_callsignPattern.hasMatch(cs)) {
      _dropMalformed(ctx, element, data, 'cs', _viewOps);
    }
    _dropInvalidString(ctx, element, data, 'av', _printablePattern);
  }

  static void _presentation(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode node,
    Map<String, Object?> data,
  ) {
    final lang = data['l'];
    if (lang is String && !_languageIds.contains(lang)) data.remove('l');
    final theme = data['th'];
    if (theme is String && theme != 'l' && theme != 'd') data.remove('th');
    if (node.field('l') == null && node.field('th') == null) {
      final diag = ShareProtocolDiagnostic(element.path, 'missing', _viewOps)
        ..field = 'l'
        ..invalidates = true;
      ctx.addDiag(diag, element);
    }
  }

  static void _effect(
    ShareReadContext ctx,
    ShareProtocolElement element,
    Map<String, Object?> data,
  ) {
    // Effect fields are validated by the generic field reader.
  }

  static void _checkEnum(
    ShareReadContext ctx,
    ShareProtocolElement element,
    Map<String, Object?> data,
    String key,
    List<String> allowed,
  ) {
    final value = data[key];
    if (value is! String) return;
    if (allowed.contains(value)) return;
    _unknownValue(
      ctx,
      element,
      data,
      key,
      value,
      ctx.semanticOps(element.typeId),
    );
  }

  static void _unknownValue(
    ShareReadContext ctx,
    ShareProtocolElement element,
    Map<String, Object?> data,
    String key,
    Object value,
    List<String> ops,
  ) {
    data.remove(key);
    final diag =
        ShareProtocolDiagnostic('${element.path}/d/$key', 'unknown_value', ops)
          ..value = value
          ..invalidates = false
          ..supportImpact = true;
    ctx.addDiag(diag, element);
  }

  static void _missingResource(
    ShareReadContext ctx,
    ShareProtocolElement element,
    Map<String, Object?> data,
    String key,
    String id,
  ) {
    data.remove(key);
    final known = _isRegisteredResource(id);
    final diag =
        ShareProtocolDiagnostic(
            '${element.path}/d/$key',
            known ? 'resource' : 'unknown_value',
            ctx.necessaryOps('c'),
          )
          ..value = id
          ..invalidates = false
          ..supportImpact = true;
    ctx.addDiag(diag, element);
  }

  static bool _isRegisteredResource(String id) {
    return ShareProtocolSchema.resources.any(
      (item) => item is Map<String, Object?> && item['id'] == id,
    );
  }

  static void _dropInvalidString(
    ShareReadContext ctx,
    ShareProtocolElement element,
    Map<String, Object?> data,
    String key,
    RegExp pattern,
  ) {
    final value = data[key];
    if (value is! String) return;
    if (pattern.hasMatch(value)) return;
    _dropMalformed(ctx, element, data, key, _viewOps);
  }

  static void _dropMalformed(
    ShareReadContext ctx,
    ShareProtocolElement element,
    Map<String, Object?> data,
    String key,
    List<String> ops,
  ) {
    data.remove(key);
    final diag =
        ShareProtocolDiagnostic('${element.path}/d/$key', 'malformed', ops)
          ..field = key
          ..invalidates = true;
    ctx.addDiag(diag, element);
  }

  static final RegExp _printablePattern = RegExp(r'^[\x20-\x7e]{1,24}$');
  static final RegExp _callsignPattern = RegExp(r'^[A-Z0-9/-]{1,16}$');
  static const Set<String> _languageIds = <String>{
    'zh-Hans',
    'zh-Hant',
    'en',
    'ja',
  };
  static const List<String> _viewOps = <String>['view'];
}
