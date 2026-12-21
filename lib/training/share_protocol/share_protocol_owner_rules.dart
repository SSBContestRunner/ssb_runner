import 'package:ssb_runner/training/share_protocol/share_json_node.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_context.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_difficulty.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_schema.dart';

typedef _EnumCheck = ({String key, List<String> allowed});
typedef _UnknownValueIssue = ({String key, Object value, List<String> ops});
typedef _ResourceRef = ({String key, String id});
typedef _PatternField = ({String key, RegExp pattern});
typedef _DropField = ({String key, List<String> ops});
typedef _OwnerHandler = void Function(
  ShareReadContext ctx,
  ShareProtocolElement element,
  ShareJsonNode node,
  Map<String, Object?> data,
);

List<String> _domainList(Object? raw) {
  if (raw is! List<Object?>) return <String>[];
  return raw.whereType<String>().toList(growable: false);
}

/// Owner-specific semantic rules beyond static field metadata.
abstract final class ShareOwnerRules {
  static final Map<String, _OwnerHandler> _handlers = <String, _OwnerHandler>{
    'r': _result,
    's': _config,
    'c': _challenge,
    'v': _versus,
    'o': _operator,
    'p': _presentation,
    'd': ShareDifficultyValidator.apply,
  };

  /// Applies semantic validation for `element.typeId`.
  static void apply(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode node,
    Map<String, Object?> data,
  ) {
    final handler = _handlers[element.typeId] ?? _effect;
    handler(ctx, element, node, data);
  }

  static void _result(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode node,
    Map<String, Object?> data,
  ) {
    _dropInvalidString(ctx, element, data, (
      key: 'av',
      pattern: _printablePattern,
    ));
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
    ShareJsonNode node,
    Map<String, Object?> data,
  ) {
    final domain = ShareProtocolSchema.domain;
    _checkEnum(ctx, element, data, (
      key: 'c',
      allowed: _domainList(domain['contests']),
    ));
    _checkEnum(ctx, element, data, (
      key: 'm',
      allowed: _domainList(domain['modes']),
    ));
    _checkEnum(ctx, element, data, (
      key: 'a',
      allowed: _accentIds(domain['accents']),
    ));
    _checkEnum(ctx, element, data, (
      key: 'ph',
      allowed: _domainList(domain['phonics']),
    ));
  }

  static List<String> _accentIds(Object? raw) {
    if (raw is! List<Object?>) return <String>[];
    final ids = <String>[];
    for (final item in raw) {
      if (item is Map<String, Object?> && item['id'] is String) {
        ids.add(item['id']! as String);
      }
    }
    return ids;
  }

  static void _challenge(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode node,
    Map<String, Object?> data,
  ) {
    final gv = data['gv'];
    if (gv is int && !ctx.environment.supportedGenerators.contains(gv)) {
      _unknownValue(ctx, element, data, (
        key: 'gv',
        value: gv,
        ops: ctx.necessaryOps('c'),
      ));
    }
    final pf = data['pf'];
    if (pf is String && !ctx.environment.supportedProfiles.contains(pf)) {
      _unknownValue(ctx, element, data, (
        key: 'pf',
        value: pf,
        ops: ctx.necessaryOps('c'),
      ));
    }
    for (final key in const <String>['pool', 'audio', 'rules']) {
      final id = data[key];
      if (id is String && !ctx.environment.supportsResource(key, id)) {
        _missingResource(ctx, element, data, (key: key, id: id));
      }
    }
  }

  static void _versus(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode node,
    Map<String, Object?> data,
  ) {
    final cs = data['cs'];
    if (cs is String && !_callsignPattern.hasMatch(cs)) {
      _dropMalformed(ctx, element, data, (key: 'cs', ops: _viewOps));
    }
    _dropInvalidString(ctx, element, data, (
      key: 'av',
      pattern: _printablePattern,
    ));
  }

  static void _operator(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode node,
    Map<String, Object?> data,
  ) {
    final cs = data['cs'];
    if (cs is String && !_callsignPattern.hasMatch(cs)) {
      _dropMalformed(ctx, element, data, (key: 'cs', ops: _viewOps));
    }
    _dropInvalidString(ctx, element, data, (
      key: 'av',
      pattern: _printablePattern,
    ));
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
    ShareJsonNode node,
    Map<String, Object?> data,
  ) {
    // Effect fields are validated by the generic field reader.
  }

  static void _checkEnum(
    ShareReadContext ctx,
    ShareProtocolElement element,
    Map<String, Object?> data,
    _EnumCheck check,
  ) {
    final value = data[check.key];
    if (value is! String) return;
    if (check.allowed.contains(value)) return;
    _unknownValue(ctx, element, data, (
      key: check.key,
      value: value,
      ops: ctx.semanticOps(element.typeId),
    ));
  }

  static void _unknownValue(
    ShareReadContext ctx,
    ShareProtocolElement element,
    Map<String, Object?> data,
    _UnknownValueIssue issue,
  ) {
    data.remove(issue.key);
    final diag =
        ShareProtocolDiagnostic(
            '${element.path}/d/${issue.key}',
            'unknown_value',
            issue.ops,
          )
          ..value = issue.value
          ..invalidates = false
          ..supportImpact = true;
    ctx.addDiag(diag, element);
  }

  static void _missingResource(
    ShareReadContext ctx,
    ShareProtocolElement element,
    Map<String, Object?> data,
    _ResourceRef resource,
  ) {
    data.remove(resource.key);
    final known = _isRegisteredResource(resource.id);
    final diag =
        ShareProtocolDiagnostic(
            '${element.path}/d/${resource.key}',
            known ? 'resource' : 'unknown_value',
            ctx.necessaryOps('c'),
          )
          ..value = resource.id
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
    _PatternField field,
  ) {
    final value = data[field.key];
    if (value is! String) return;
    if (field.pattern.hasMatch(value)) return;
    _dropMalformed(ctx, element, data, (key: field.key, ops: _viewOps));
  }

  static void _dropMalformed(
    ShareReadContext ctx,
    ShareProtocolElement element,
    Map<String, Object?> data,
    _DropField field,
  ) {
    data.remove(field.key);
    final diag =
        ShareProtocolDiagnostic(
            '${element.path}/d/${field.key}',
            'malformed',
            field.ops,
          )
          ..field = field.key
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
