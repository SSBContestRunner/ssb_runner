import 'package:ssb_runner/training/share_protocol/share_json_node.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_context.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_owner_rules.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_schema.dart';

typedef _FieldReader = void Function(
  _FieldState state,
  ShareProtocolFieldSpec spec,
  ShareJsonNode node,
);

/// Reads registered fields of one element using registry metadata.
abstract final class ShareFieldReader {
  /// Validates [dataNode] against the owner's field table.
  static Map<String, Object?> read(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode dataNode,
  ) {
    final out = <String, Object?>{};
    if (dataNode.kind != ShareJsonKind.object) {
      _malformed(ctx, element, element.path, 'd');
      return out;
    }
    final known = _knownFieldKeys(element.typeId);
    final state = _FieldState(ctx, element, out);
    for (final entry in dataNode.entries) {
      final key = entry.key;
      final path = '${element.path}/d/$key';
      if (!known.contains(key)) {
        _unknownKey(ctx, element, path, key);
        continue;
      }
      if (ctx.lexerPaths.contains(path)) continue;
      final spec = ShareProtocolSchema.field(element.typeId, key);
      if (spec != null) _readField(state, spec, entry.value);
    }
    _checkMissing(ctx, element, dataNode, known);
    ShareOwnerRules.apply(ctx, element, dataNode, out);
    return out;
  }

  static List<String> _knownFieldKeys(String owner) {
    final type = ShareProtocolSchema.type(owner);
    if (type == null) return const <String>[];
    return type.fields
        .where((key) => !key.contains('.'))
        .where((key) => ShareProtocolSchema.field(owner, key) != null)
        .toList(growable: false);
  }

  static final Map<String, _FieldReader> _readers = <String, _FieldReader>{
    'int': _readInt,
    'string': _readStringField,
    'bool': _readBoolField,
    'object': _readObjectField,
  };

  static void _readField(
    _FieldState state,
    ShareProtocolFieldSpec spec,
    ShareJsonNode node,
  ) {
    final reader = _readers[spec.type] ?? _readUnsupportedField;
    reader(state, spec, node);
  }

  static void _readStringField(
    _FieldState state,
    ShareProtocolFieldSpec spec,
    ShareJsonNode node,
  ) {
    if (node.kind != ShareJsonKind.string) {
      _malformedField(state, spec);
      return;
    }
    state.out[spec.key] = node.stringValue;
  }

  static void _readBoolField(
    _FieldState state,
    ShareProtocolFieldSpec spec,
    ShareJsonNode node,
  ) {
    if (node.kind != ShareJsonKind.boolValue) {
      _malformedField(state, spec);
      return;
    }
    state.out[spec.key] = node.boolValue;
  }

  static void _readObjectField(
    _FieldState state,
    ShareProtocolFieldSpec spec,
    ShareJsonNode node,
  ) {
    if (node.kind != ShareJsonKind.object) _malformedField(state, spec);
  }

  static void _readUnsupportedField(
    _FieldState state,
    ShareProtocolFieldSpec spec,
    ShareJsonNode node,
  ) {
    _malformedField(state, spec);
  }

  static void _readInt(
    _FieldState state,
    ShareProtocolFieldSpec spec,
    ShareJsonNode node,
  ) {
    if (node.kind != ShareJsonKind.number) {
      _malformedField(state, spec);
      return;
    }
    final value = node.intValue;
    if (value == null) return;
    final error = _rangeError(state, spec.range, value);
    if (error != null) {
      final diag =
          ShareProtocolDiagnostic(
              _fieldPath(state, spec.key),
              'range',
              state.ctx.semanticOps(state.element.typeId),
            )
            ..value = value
            ..max = error.reportedMax
            ..invalidates = true;
      state.ctx.addDiag(diag, state.element);
      return;
    }
    state.out[spec.key] = value;
  }

  static _RangeFailure? _rangeError(
    _FieldState state,
    String? spec,
    int value,
  ) {
    final parts = spec?.split('..');
    if (parts == null || parts.length != 2) return null;
    final min = int.tryParse(parts[0]);
    final bound = min == null ? null : _maxBound(state, parts[1]);
    if (min == null || bound == null) return null;
    return value < min || value > bound.limit
        ? _RangeFailure(bound.reportedMax)
        : null;
  }

  static _RangeBound? _maxBound(_FieldState state, String text) {
    final parsed = int.tryParse(text);
    if (parsed != null) return _RangeBound(parsed, null);
    final owner = state.element.typeId;
    if (text != 'q' || (owner != 'r' && owner != 'v')) return null;
    final bound = state.out['q'];
    if (bound is! int) return null;
    return _RangeBound(bound, bound);
  }

  static String _fieldPath(_FieldState state, String key) {
    return '${state.element.path}/d/$key';
  }

  static void _malformedField(_FieldState state, ShareProtocolFieldSpec spec) {
    _malformed(state.ctx, state.element, _fieldPath(state, spec.key), spec.key);
  }

  static void _checkMissing(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode dataNode,
    List<String> known,
  ) {
    for (final key in known) {
      final spec = ShareProtocolSchema.field(element.typeId, key);
      if (spec == null || spec.presence != 'required') continue;
      if (dataNode.field(key) != null) continue;
      final diag =
          ShareProtocolDiagnostic(
              element.path,
              'missing',
              ctx.semanticOps(element.typeId),
            )
            ..field = key
            ..invalidates = true
            ..supportImpact = !(element.typeId == 'c' && key == 'gv');
      ctx.addDiag(diag, element);
    }
  }

  static void _unknownKey(
    ShareReadContext ctx,
    ShareProtocolElement element,
    String path,
    String key,
  ) {
    final diag =
        ShareProtocolDiagnostic(
            path,
            'unknown_value',
            ctx.necessaryOps(element.typeId),
          )
          ..key = key
          ..invalidates = false
          ..supportImpact = true;
    ctx.addDiag(diag, element);
  }

  static void _malformed(
    ShareReadContext ctx,
    ShareProtocolElement element,
    String path,
    String field,
  ) {
    final diag =
        ShareProtocolDiagnostic(
            path,
            'malformed',
            ctx.semanticOps(element.typeId),
          )
          ..field = field
          ..invalidates = true;
    ctx.addDiag(diag, element);
  }
}

class _FieldState {
  const new(this.ctx, this.element, this.out);

  final ShareReadContext ctx;
  final ShareProtocolElement element;
  final Map<String, Object?> out;
}

class _RangeFailure {
  const new(this.reportedMax);

  final int? reportedMax;
}

class _RangeBound {
  const new(this.limit, this.reportedMax);

  final int limit;
  final int? reportedMax;
}
