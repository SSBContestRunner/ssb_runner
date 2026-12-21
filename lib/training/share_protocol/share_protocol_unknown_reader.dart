import 'package:ssb_runner/training/share_protocol/share_json_lexer.dart';
import 'package:ssb_runner/training/share_protocol/share_json_node.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_context.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_limits.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';

final RegExp _typePattern = RegExp(r'^[a-z][a-z0-9._-]{0,31}$');

/// Validates the public shell of unknown element subtrees.
abstract final class ShareProtocolUnknownReader {
  /// Records an unknown type and validates its public structural fields.
  static void read(
    ShareReadContext ctx,
    ShareJsonNode node,
    ShareProtocolElement owner,
    ShareProtocolElement? parent,
  ) {
    final ops = _unknownOps(parent);
    _recordUnknownType(ctx, owner, parent);
    _UnknownScan(ctx, owner, ops).readPublic(node, owner.path, owner.depth);
  }

  /// Operations affected by an unknown element at [parent].
  static List<String> opsFor(ShareProtocolElement? parent) {
    return _unknownOps(parent);
  }

  static List<String> _unknownOps(ShareProtocolElement? parent) {
    return parent == null
        ? const <String>['view']
        : const <String>['d', 's', 'c'];
  }

  static void _recordUnknownType(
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
}

class _UnknownScan {
  new(this.ctx, this.owner, this.ops);

  final ShareReadContext ctx;
  final ShareProtocolElement owner;
  final List<String> ops;

  void readPublic(ShareJsonNode node, String path, int depth) {
    _checkData(node, path);
    _checkRequirements(node, path);
    final children = node.field('e');
    if (children == null) return;
    if (children.kind != ShareJsonKind.array || children.items.isEmpty) {
      _addDiagnostic(path, 'malformed', 'e');
      return;
    }
    for (var index = 0; index < children.items.length; index++) {
      _scanElement(children.items[index], '$path/e/$index', depth + 1);
    }
  }

  void _checkData(ShareJsonNode node, String path) {
    final dataNode = node.field('d');
    if (dataNode == null) {
      _addDiagnostic(path, 'missing', 'd');
      return;
    }
    if (dataNode.kind != ShareJsonKind.object) {
      _addDiagnostic(path, 'malformed', 'd');
    }
  }

  void _checkRequirements(ShareJsonNode node, String path) {
    final reqNode = node.field('req');
    if (reqNode == null) return;
    if (reqNode.kind != ShareJsonKind.object || reqNode.entries.isEmpty) {
      _addDiagnostic(path, 'malformed', 'req');
    }
  }

  void _scanElement(ShareJsonNode node, String path, int depth) {
    _countElement(depth);
    if (node.kind != ShareJsonKind.object) {
      _addDiagnostic(path, 'malformed', null);
      return;
    }
    final typeNode = node.field('t');
    final typeId = typeNode != null && typeNode.kind == ShareJsonKind.string
        ? typeNode.stringValue!
        : '';
    if (!_typePattern.hasMatch(typeId)) {
      _addDiagnostic(path, 'malformed', 't');
    }
    readPublic(node, path, depth);
  }

  void _countElement(int depth) {
    ctx.totalElements++;
    if (ctx.totalElements > ShareProtocolLimits.totalElements ||
        depth > ShareProtocolLimits.elementDepth) {
      throw ShareJsonFatal('limit', '/');
    }
  }

  void _addDiagnostic(String path, String reason, String? field) {
    final diag = ShareProtocolDiagnostic(path, reason, ops)
      ..field = field
      ..invalidates = true;
    ctx.addDiag(diag, owner);
  }
}
