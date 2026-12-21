import 'package:ssb_runner/training/share_protocol/share_json_lexer.dart';
import 'package:ssb_runner/training/share_protocol/share_json_node.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_context.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_effects.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_fields.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_limits.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_requirements.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_schema.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_unknown_reader.dart';

final RegExp _typePattern = RegExp(r'^[a-z][a-z0-9._-]{0,31}$');
const Set<String> _commonKeys = <String>{'t', 'd', 'e', 'req', 'x'};
typedef _MalformedSpec = ({String path, String? field, List<String> ops});

/// Reads the ordered element tree from the root `e` array.
abstract final class ShareElementReader {
  /// Reads all top-level elements.
  static void readAll(ShareReadContext ctx, List<ShareJsonNode> items) {
    if (items.isEmpty) throw ShareJsonFatal('envelope', '/');
    // Dependencies on challenge use the presence of `c` regardless of where
    // it appears in the ordered top-level list.
    for (final item in items) {
      if (item.kind != ShareJsonKind.object) continue;
      final typeNode = item.field('t');
      if (typeNode != null &&
          typeNode.kind == ShareJsonKind.string &&
          typeNode.stringValue == 'c') {
        ctx.hasChallengeType = true;
        break;
      }
    }
    for (var index = 0; index < items.length; index++) {
      final frame = _ElementFrame(items[index], '/e/$index', 1, null);
      final element = _readElement(ctx, frame);
      ctx.topLevel.add(element);
    }
  }

  static ShareProtocolElement _readElement(
    ShareReadContext ctx,
    _ElementFrame frame,
  ) {
    _checkElementLimits(ctx, frame.depth);
    final element = ShareProtocolElement('', frame.path, <String, Object?>{})
      ..depth = frame.depth
      ..known = true;
    ctx.register(element);
    if (frame.node.kind != ShareJsonKind.object) {
      return _invalidElement(ctx, element, frame, null);
    }
    final typeId = _typeId(frame.node);
    if (!_typePattern.hasMatch(typeId)) {
      return _invalidElement(ctx, element, frame, 't');
    }
    final typed = ShareProtocolElement(typeId, frame.path, <String, Object?>{})
      ..depth = frame.depth
      ..known = true;
    ctx.register(typed);
    final knownLocally =
        ShareProtocolSchema.isKnownType(typeId) &&
        ctx.environment.supportedTypes.contains(typeId);
    final ops = knownLocally
        ? ctx.necessaryOps(typeId)
        : ShareProtocolUnknownReader.opsFor(frame.parent);
    _readCommonKeys(ctx, typed, frame.node, ops);
    if (!knownLocally) {
      ShareProtocolUnknownReader.read(ctx, frame.node, typed, frame.parent);
      return typed;
    }
    _readData(ctx, typed, frame.node);
    ShareProtocolRequirementReader.read(ctx, typed, frame.node.field('req'));
    _readChildren(ctx, typed, frame.node, frame.depth);
    return typed;
  }

  static void _checkElementLimits(ShareReadContext ctx, int depth) {
    ctx.totalElements++;
    if (ctx.totalElements > ShareProtocolLimits.totalElements) {
      throw ShareJsonFatal('limit', '/');
    }
    if (depth > ShareProtocolLimits.elementDepth) {
      throw ShareJsonFatal('limit', '/');
    }
  }

  static String _typeId(ShareJsonNode node) {
    final typeNode = node.field('t');
    if (typeNode == null || typeNode.kind != ShareJsonKind.string) return '';
    return typeNode.stringValue!;
  }

  static ShareProtocolElement _invalidElement(
    ShareReadContext ctx,
    ShareProtocolElement element,
    _ElementFrame frame,
    String? field,
  ) {
    _addMalformed(ctx, element, (
      path: frame.path,
      field: field,
      ops: const <String>['view'],
    ));
    element.known = false;
    return element;
  }

  static void _readCommonKeys(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode node,
    List<String> ops,
  ) {
    for (final entry in node.entries) {
      if (_commonKeys.contains(entry.key)) continue;
      final diag =
          ShareProtocolDiagnostic(
              '${element.path}/${entry.key}',
              'unknown_value',
              ops,
            )
            ..key = entry.key
            ..invalidates = false
            ..supportImpact = true;
      ctx.addDiag(diag, element);
    }
  }

  static void _readData(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode node,
  ) {
    final dataNode = node.field('d');
    if (dataNode == null) {
      final diag =
          ShareProtocolDiagnostic(
              element.path,
              'missing',
              ctx.semanticOps(element.typeId),
            )
            ..field = 'd'
            ..invalidates = true;
      ctx.addDiag(diag, element);
      return;
    }
    if (dataNode.kind != ShareJsonKind.object) {
      _addMalformed(ctx, element, (
        path: element.path,
        field: 'd',
        ops: ctx.semanticOps(element.typeId),
      ));
      return;
    }
    element.data = ShareFieldReader.read(ctx, element, dataNode);
  }

  static void _readChildren(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode node,
    int depth,
  ) {
    final type = ShareProtocolSchema.type(element.typeId);
    final allowed = type?.allowedChildTypes ?? const <String>[];
    final eNode = node.field('e');
    if (allowed.isEmpty) {
      _rejectLeafChildren(ctx, element, eNode);
      return;
    }
    if (eNode == null) {
      ShareElementEffects.verifyDifficulty(ctx, element);
      return;
    }
    if (eNode.kind != ShareJsonKind.array || eNode.items.isEmpty) {
      _addMalformed(ctx, element, (
        path: element.path,
        field: 'e',
        ops: ctx.semanticOps(element.typeId),
      ));
      return;
    }
    for (var index = 0; index < eNode.items.length; index++) {
      final frame = _ElementFrame(
        eNode.items[index],
        '${element.path}/e/$index',
        depth + 1,
        element,
      );
      element.children.add(_readElement(ctx, frame));
    }
    ShareElementEffects.check(ctx, element);
    ShareElementEffects.verifyDifficulty(ctx, element);
  }

  static void _rejectLeafChildren(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode? eNode,
  ) {
    if (eNode == null) return;
    if (eNode.kind != ShareJsonKind.array || eNode.items.isEmpty) {
      _addMalformed(ctx, element, (
        path: element.path,
        field: 'e',
        ops: ctx.semanticOps(element.typeId),
      ));
      return;
    }
    final diag =
        ShareProtocolDiagnostic(
            element.path,
            'unknown_value',
            ctx.necessaryOps(element.typeId),
          )
          ..key = 'e'
          ..invalidates = false
          ..supportImpact = true;
    ctx.addDiag(diag, element);
  }

  static void _addMalformed(
    ShareReadContext ctx,
    ShareProtocolElement element,
    _MalformedSpec spec,
  ) {
    final diag = ShareProtocolDiagnostic(spec.path, 'malformed', spec.ops)
      ..field = spec.field
      ..invalidates = true;
    ctx.addDiag(diag, element);
  }
}

class _ElementFrame {
  const new(this.node, this.path, this.depth, this.parent);

  final ShareJsonNode node;
  final String path;
  final int depth;
  final ShareProtocolElement? parent;
}
