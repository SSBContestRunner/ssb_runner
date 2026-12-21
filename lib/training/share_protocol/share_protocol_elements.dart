import 'package:ssb_runner/training/share_protocol/share_json_lexer.dart';
import 'package:ssb_runner/training/share_protocol/share_json_node.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_context.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_difficulty.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_fields.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_limits.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_schema.dart';

final RegExp _typePattern = RegExp(r'^[a-z][a-z0-9._-]{0,31}$');
final RegExp _capabilityPattern = RegExp(r'^[a-z][a-z0-9._-]{0,47}$');
const Set<String> _commonKeys = <String>{'t', 'd', 'e', 'req', 'x'};
const Set<String> _requirementOps = <String>{'d', 's', 'c'};

/// Reads the ordered element tree from the root `e` array.
abstract final class ShareElementReader {
  /// Reads all top-level elements.
  static void readAll(ShareReadContext ctx, List<ShareJsonNode> items) {
    if (items.isEmpty) throw ShareJsonFatal('envelope', '/');
    for (var index = 0; index < items.length; index++) {
      final element = _readElement(ctx, items[index], '/e/$index', 1, null);
      ctx.topLevel.add(element);
      if (element.typeId == 'c') ctx.hasChallengeType = true;
    }
  }

  static ShareProtocolElement _readElement(
    ShareReadContext ctx,
    ShareJsonNode node,
    String path,
    int depth,
    ShareProtocolElement? parent,
  ) {
    ctx.totalElements++;
    if (ctx.totalElements > ShareProtocolLimits.totalElements) {
      throw ShareJsonFatal('limit', '/');
    }
    if (depth > ShareProtocolLimits.elementDepth) {
      throw ShareJsonFatal('limit', '/');
    }
    final element = ShareProtocolElement('', path, <String, Object?>{})
      ..depth = depth
      ..known = true;
    ctx.register(element);
    if (node.kind != ShareJsonKind.object) {
      _addMalformed(ctx, element, path, null, <String>['view']);
      element.known = false;
      return element;
    }
    final typeNode = node.field('t');
    final typeId = typeNode != null && typeNode.kind == ShareJsonKind.string
        ? typeNode.stringValue!
        : '';
    if (!_typePattern.hasMatch(typeId)) {
      _addMalformed(ctx, element, path, 't', <String>['view']);
      element.known = false;
      return element;
    }
    final typedElement = ShareProtocolElement(typeId, path, <String, Object?>{})
      ..depth = depth
      ..known = true;
    ctx.register(typedElement);
    _readCommonKeys(ctx, typedElement, node, parent);
    final knownLocally =
        ShareProtocolSchema.isKnownType(typeId) &&
        ctx.environment.supportedTypes.contains(typeId);
    if (!knownLocally) {
      _unknownType(ctx, typedElement, parent);
      return typedElement;
    }
    _readData(ctx, typedElement, node);
    _readRequirements(ctx, typedElement, node.field('req'));
    _readChildren(ctx, typedElement, node, depth);
    return typedElement;
  }

  static void _readCommonKeys(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode node,
    ShareProtocolElement? parent,
  ) {
    for (final entry in node.entries) {
      if (_commonKeys.contains(entry.key)) continue;
      final diag =
          ShareProtocolDiagnostic(
              '${element.path}/${entry.key}',
              'unknown_value',
              ctx.necessaryOps(element.typeId),
            )
            ..key = entry.key
            ..invalidates = false
            ..supportImpact = true;
      ctx.addDiag(diag, element);
    }
  }

  static void _unknownType(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareProtocolElement? parent,
  ) {
    final underDifficulty = parent != null;
    final diag =
        ShareProtocolDiagnostic(
            element.path,
            'unknown_type',
            underDifficulty ? <String>['d', 's', 'c'] : <String>['view'],
          )
          ..type = element.typeId
          ..invalidates = false
          ..supportImpact = true;
    ctx.addDiag(diag, element);
    element.known = false;
    if (underDifficulty) ctx.hasUnknownEffect = true;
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
      _addMalformed(
        ctx,
        element,
        element.path,
        'd',
        ctx.semanticOps(element.typeId),
      );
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
      if (element.typeId == 'd') _verifyDifficulty(ctx, element);
      return;
    }
    if (eNode.kind != ShareJsonKind.array || eNode.items.isEmpty) {
      _addMalformed(
        ctx,
        element,
        element.path,
        'e',
        ctx.semanticOps(element.typeId),
      );
      return;
    }
    for (var index = 0; index < eNode.items.length; index++) {
      final child = _readElement(
        ctx,
        eNode.items[index],
        '${element.path}/e/$index',
        depth + 1,
        element,
      );
      element.children.add(child);
    }
    _checkEffects(ctx, element);
    _verifyDifficulty(ctx, element);
  }

  static void _rejectLeafChildren(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode? eNode,
  ) {
    if (eNode == null) return;
    if (eNode.kind != ShareJsonKind.array || eNode.items.isEmpty) {
      _addMalformed(
        ctx,
        element,
        element.path,
        'e',
        ctx.semanticOps(element.typeId),
      );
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

  static void _checkEffects(
    ShareReadContext ctx,
    ShareProtocolElement element,
  ) {
    final counts = <String, int>{};
    final childTypes = element.children.map((child) => child.typeId).toSet();
    for (final child in element.children) {
      if (!child.known) continue;
      counts[child.typeId] = (counts[child.typeId] ?? 0) + 1;
      _checkEffectRelations(ctx, element, child, childTypes);
    }
    counts.forEach((typeId, count) {
      if (count < 2) return;
      for (final child in element.children) {
        if (child.typeId != typeId) continue;
        final diag =
            ShareProtocolDiagnostic(child.path, 'duplicate', <String>[
                'd',
                's',
                'c',
              ])
              ..type = typeId
              ..invalidates = true;
        ctx
          ..addDiag(diag, child)
          ..addDiag(diag, element);
      }
    });
  }

  static void _checkEffectRelations(
    ShareReadContext ctx,
    ShareProtocolElement parent,
    ShareProtocolElement child,
    Set<String> siblingTypes,
  ) {
    final spec = ShareProtocolSchema.type(child.typeId);
    if (spec == null) return;
    final parentId = parent.data['id'];
    final appliesTo = spec.appliesToDifficultyId;
    if (appliesTo != null && parentId != appliesTo) {
      final diag =
          ShareProtocolDiagnostic(child.path, 'conflict', <String>[
              'd',
              's',
              'c',
            ])
            ..field = 'id'
            ..invalidates = false
            ..supportImpact = true;
      ctx.addDiag(diag, child);
    }
    final mode = spec.requiredMode;
    if (mode != null && parent.data['m'] != mode) {
      final diag =
          ShareProtocolDiagnostic(child.path, 'conflict', <String>[
              'd',
              's',
              'c',
            ])
            ..field = 'm'
            ..invalidates = false
            ..supportImpact = true;
      ctx.addDiag(diag, child);
    }
    if ((child.typeId == 'leak' || child.typeId == 'spl') &&
        !siblingTypes.contains('adj')) {
      final diag =
          ShareProtocolDiagnostic(parent.path, 'missing', <String>[
              'd',
              's',
              'c',
            ])
            ..field = 'adj'
            ..invalidates = true;
      ctx.addDiag(diag, parent);
    }
  }

  static void _verifyDifficulty(
    ShareReadContext ctx,
    ShareProtocolElement element,
  ) {
    if (element.typeId == 'd') {
      ShareDifficultyValidator.verifyFingerprint(ctx, element);
    }
  }

  static void _readRequirements(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode? reqNode,
  ) {
    if (reqNode == null) return;
    if (reqNode.kind != ShareJsonKind.object) {
      _addMalformed(
        ctx,
        element,
        element.path,
        'req',
        ctx.semanticOps(element.typeId),
      );
      return;
    }
    for (final entry in reqNode.entries) {
      _readRequirementOps(ctx, element, entry.key, entry.value);
    }
  }

  static void _readRequirementOps(
    ShareReadContext ctx,
    ShareProtocolElement element,
    String op,
    ShareJsonNode node,
  ) {
    final path = '${element.path}/req/$op';
    final allowed = _allowedRequirementOps(element.typeId);
    if (!_requirementOps.contains(op)) {
      final diag =
          ShareProtocolDiagnostic(path, 'unknown_value', <String>['view'])
            ..key = op
            ..invalidates = false
            ..supportImpact = true;
      ctx.addDiag(diag, element);
      return;
    }
    if (!allowed.contains(op)) {
      _addMalformed(ctx, element, path, op, <String>[op]);
      return;
    }
    if (node.kind != ShareJsonKind.array || node.items.isEmpty) {
      _addMalformed(ctx, element, path, op, <String>[op]);
      return;
    }
    final seen = <String>{};
    for (var index = 0; index < node.items.length; index++) {
      _readRequirementItem(ctx, element, op, node.items[index], index, seen);
    }
  }

  static void _readRequirementItem(
    ShareReadContext ctx,
    ShareProtocolElement element,
    String op,
    ShareJsonNode item,
    int index,
    Set<String> seen,
  ) {
    final path = '${element.path}/req/$op/$index';
    ctx.totalReqCount = (ctx.totalReqCount ?? 0) + 1;
    if (ctx.totalReqCount! > ShareProtocolLimits.reqTotal) {
      if (!ctx.reqTotalReported) {
        ctx.reqTotalReported = true;
        final diag = ShareProtocolDiagnostic('/', 'limit', <String>[op])
          ..invalidates = true;
        ctx.addDiag(diag, element);
      }
      return;
    }
    if (index >= ShareProtocolLimits.reqPerElementPerOperation) {
      if (index == ShareProtocolLimits.reqPerElementPerOperation) {
        final diag = ShareProtocolDiagnostic(path, 'limit', <String>[op])
          ..invalidates = true;
        ctx.addDiag(diag, element);
      }
      return;
    }
    final value = item.kind == ShareJsonKind.string ? item.stringValue! : '';
    if (!_capabilityPattern.hasMatch(value)) {
      _addMalformed(ctx, element, path, 'capability', <String>[op]);
      return;
    }
    if (!seen.add(value)) {
      final diag = ShareProtocolDiagnostic(path, 'duplicate', <String>[op])
        ..value = value
        ..invalidates = true;
      ctx.addDiag(diag, element);
      return;
    }
    element.requirements.putIfAbsent(op, () => <String>[]).add(value);
    if (ctx.environment.supportedCapabilities.contains(value)) return;
    final diag = ShareProtocolDiagnostic(path, 'capability', <String>[op])
      ..capability = value
      ..invalidates = false
      ..supportImpact = false;
    ctx.addDiag(diag, element);
  }

  static List<String> _allowedRequirementOps(String typeId) {
    return switch (typeId) {
      'r' || 'c' => <String>['c'],
      's' => <String>['s', 'c'],
      'o' || 'v' || 'p' => const <String>[],
      _ => <String>['d', 's', 'c'],
    };
  }

  static void _addMalformed(
    ShareReadContext ctx,
    ShareProtocolElement element,
    String path,
    String? field,
    List<String> ops,
  ) {
    final diag = ShareProtocolDiagnostic(path, 'malformed', ops)
      ..field = field
      ..invalidates = true;
    ctx.addDiag(diag, element);
  }
}
