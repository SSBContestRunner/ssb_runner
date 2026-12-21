import 'package:ssb_runner/training/share_protocol/share_json_node.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_context.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_limits.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';

final RegExp _capabilityPattern = RegExp(r'^[a-z][a-z0-9._-]{0,47}$');
const Set<String> _requirementOps = <String>{'d', 's', 'c'};

/// Reads capability requirements declared by one known element.
abstract final class ShareProtocolRequirementReader {
  /// Validates and stores requirements for [element].
  static void read(
    ShareReadContext ctx,
    ShareProtocolElement element,
    ShareJsonNode? reqNode,
  ) {
    _RequirementRun(ctx, element).read(reqNode);
  }
}

class _RequirementRun {
  new(this.ctx, this.element);

  final ShareReadContext ctx;
  final ShareProtocolElement element;

  void read(ShareJsonNode? reqNode) {
    if (reqNode == null) return;
    if (reqNode.kind != ShareJsonKind.object || reqNode.entries.isEmpty) {
      _addMalformed(element.path, 'req', ctx.semanticOps(element.typeId));
      return;
    }
    for (final entry in reqNode.entries) {
      _readOps(entry.key, entry.value);
    }
  }

  void _readOps(String op, ShareJsonNode node) {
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
      _addMalformed(path, op, <String>[op]);
      return;
    }
    if (node.kind != ShareJsonKind.array || node.items.isEmpty) {
      _addMalformed(path, op, <String>[op]);
      return;
    }
    final seen = <String>{};
    for (var index = 0; index < node.items.length; index++) {
      _readItem(op, node.items[index], index, seen);
    }
  }

  void _readItem(String op, ShareJsonNode item, int index, Set<String> seen) {
    final path = '${element.path}/req/$op/$index';
    ctx.totalReqCount = (ctx.totalReqCount ?? 0) + 1;
    if (_reportTotalLimit(op)) return;
    if (_checkPerOpLimit(op, path, index)) return;
    final value = item.kind == ShareJsonKind.string ? item.stringValue! : '';
    if (!_capabilityPattern.hasMatch(value)) {
      _addMalformed(path, 'capability', <String>[op]);
      return;
    }
    if (!seen.add(value)) {
      final diag = ShareProtocolDiagnostic(path, 'duplicate', <String>[op])
        ..value = value
        ..invalidates = true;
      ctx.addDiag(diag, element);
      return;
    }
    _acceptCapability(op, path, value);
  }

  bool _reportTotalLimit(String op) {
    if (ctx.totalReqCount! <= ShareProtocolLimits.reqTotal) return false;
    if (!ctx.reqTotalReported) {
      ctx.reqTotalReported = true;
      final diag = ShareProtocolDiagnostic('/', 'limit', <String>[op])
        ..invalidates = true;
      ctx.addDiag(diag, element);
    }
    return true;
  }

  bool _checkPerOpLimit(String op, String path, int index) {
    const limit = ShareProtocolLimits.reqPerElementPerOperation;
    if (index < limit) return false;
    if (index == limit) {
      final diag = ShareProtocolDiagnostic(path, 'limit', <String>[op])
        ..invalidates = true;
      ctx.addDiag(diag, element);
    }
    return true;
  }

  void _acceptCapability(String op, String path, String value) {
    element.requirements.putIfAbsent(op, () => <String>[]).add(value);
    if (ctx.environment.supportedCapabilities.contains(value)) return;
    final diag = ShareProtocolDiagnostic(path, 'capability', <String>[op])
      ..capability = value
      ..invalidates = false
      ..supportImpact = false;
    ctx.addDiag(diag, element);
  }

  void _addMalformed(String path, String? field, List<String> ops) {
    final diag = ShareProtocolDiagnostic(path, 'malformed', ops)
      ..field = field
      ..invalidates = true;
    ctx.addDiag(diag, element);
  }
}

List<String> _allowedRequirementOps(String typeId) {
  return switch (typeId) {
    'r' || 'c' => <String>['c'],
    's' => <String>['s', 'c'],
    'o' || 'v' || 'p' => const <String>[],
    _ => <String>['d', 's', 'c'],
  };
}
