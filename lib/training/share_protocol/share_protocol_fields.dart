import 'package:ssb_runner/training/share_protocol/share_json_node.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_context.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_owner_rules.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_schema.dart';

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
    for (final entry in dataNode.entries) {
      final key = entry.key;
      final path = '${element.path}/d/$key';
      if (!known.contains(key)) {
        _unknownKey(ctx, element, path, key);
        continue;
      }
      if (ctx.lexerPaths.contains(path)) continue;
      _readField(ctx, element, key, entry.value, path, out);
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

  static void _readField(
    ShareReadContext ctx,
    ShareProtocolElement element,
    String key,
    ShareJsonNode node,
    String path,
    Map<String, Object?> out,
  ) {
    final spec = ShareProtocolSchema.field(element.typeId, key);
    if (spec == null) return;
    switch (spec.type) {
      case 'int':
        _readInt(ctx, element, key, node, path, out, spec.range);
      case 'string':
        if (node.kind != ShareJsonKind.string) {
          _malformed(ctx, element, path, key);
        } else {
          out[key] = node.stringValue;
        }
      case 'bool':
        if (node.kind != ShareJsonKind.boolValue) {
          _malformed(ctx, element, path, key);
        } else {
          out[key] = node.boolValue;
        }
      case 'object':
        if (node.kind != ShareJsonKind.object) {
          _malformed(ctx, element, path, key);
        }
      default:
        _malformed(ctx, element, path, key);
    }
  }

  static void _readInt(
    ShareReadContext ctx,
    ShareProtocolElement element,
    String key,
    ShareJsonNode node,
    String path,
    Map<String, Object?> out,
    String? rangeSpec,
  ) {
    if (node.kind != ShareJsonKind.number) {
      _malformed(ctx, element, path, key);
      return;
    }
    final value = node.intValue;
    if (value == null) return;
    final error = _rangeError(ctx, element.typeId, rangeSpec, value, out);
    if (error != null) {
      final diag =
          ShareProtocolDiagnostic(
              path,
              'range',
              ctx.semanticOps(element.typeId),
            )
            ..value = value
            ..max = error.max
            ..invalidates = true;
      ctx.addDiag(diag, element);
      return;
    }
    out[key] = value;
  }

  static _RangeFailure? _rangeError(
    ShareReadContext ctx,
    String owner,
    String? spec,
    int value,
    Map<String, Object?> data,
  ) {
    if (spec == null) return null;
    final parts = spec.split('..');
    if (parts.length != 2) return null;
    final min = int.tryParse(parts[0]);
    if (min == null) return null;
    var max = int.tryParse(parts[1]);
    int? reportedMax;
    if (max == null) {
      final maxKey = parts[1];
      if (maxKey == 'q' && (owner == 'r' || owner == 'v')) {
        final bound = data['q'];
        if (bound is! int) return null;
        max = bound;
        reportedMax = bound;
      } else {
        return null;
      }
    }
    if (value < min || value > max) {
      return _RangeFailure(reportedMax);
    }
    return null;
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

class _RangeFailure {
  const new(this.max);

  final int? max;
}
