import 'package:ssb_runner/training/share_protocol/share_protocol_environment.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_limits.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';

/// Shared state while reading one new-format message.
class ShareReadContext {
  new(this.environment);

  /// Local reader capabilities.
  final ShareProtocolEnvironment environment;

  /// All diagnostics in input order.
  final List<ShareProtocolDiagnostic> diagnostics = <ShareProtocolDiagnostic>[];

  /// Ordered top-level elements.
  final List<ShareProtocolElement> topLevel = <ShareProtocolElement>[];

  /// All parsed elements keyed by JSON pointer path.
  final Map<String, ShareProtocolElement> elementsByPath =
      <String, ShareProtocolElement>{};

  /// Total elements visited (including nested effects).
  int totalElements = 0;

  /// Whether a top-level element declared type `c`.
  bool hasChallengeType = false;

  /// Whether an unknown effect child appeared under a custom difficulty.
  bool hasUnknownEffect = false;

  /// Whether a top-level singleton duplicate makes the message invalid.
  bool messageInvalid = false;

  /// Whether the global requirement budget diagnostic was reported.
  bool reqTotalReported = false;

  /// Total declared capability requirements seen in the message.
  int? totalReqCount;

  /// Paths already reported by the strict JSON lexer.
  final Set<String> lexerPaths = <String>{};

  /// Whether a top-level challenge element exists.
  bool get hasChallengeElement => hasChallengeType;

  /// Registers a parsed element by path.
  void register(ShareProtocolElement element) {
    elementsByPath[element.path] = element;
  }

  /// Adds a diagnostic, optionally attaching it to one element.
  void addDiag(ShareProtocolDiagnostic diagnostic, [ShareProtocolElement? el]) {
    diagnostics.add(diagnostic);
    if (el != null) el.diagnostics.add(diagnostic);
  }

  /// Orders operation keys canonically.
  List<String> orderedOps(Iterable<String> ops) {
    final wanted = ops.toSet();
    return ShareProtocolLimits.operationKeys
        .where(wanted.contains)
        .toList(growable: false);
  }

  /// Operations whose inputs include this element type for semantic checks.
  List<String> semanticOps(String typeId) {
    return switch (typeId) {
      'r' => orderedOps(<String>[
        'view',
        'savePoster',
        if (hasChallengeElement) 'c',
      ]),
      's' => <String>['s', 'c'],
      'd' => <String>['d', 's', 'c'],
      'c' => <String>['c'],
      'o' || 'v' || 'p' => <String>['view'],
      _ => <String>['d', 's', 'c'],
    };
  }

  /// Operations that require this element as necessary input.
  List<String> necessaryOps(String typeId) {
    return switch (typeId) {
      'r' => orderedOps(<String>['savePoster', if (hasChallengeElement) 'c']),
      's' => <String>['s', 'c'],
      'd' => <String>['d', 's', 'c'],
      'c' => <String>['c'],
      'o' || 'v' || 'p' => <String>['view'],
      _ => <String>['d', 's', 'c'],
    };
  }

  /// Operations affected by a duplicate object key inside [typeId] data.
  List<String> duplicateDataOps(String typeId) {
    return switch (typeId) {
      'r' => <String>['savePoster', 'c'],
      's' => <String>['s', 'c'],
      'd' => <String>['d', 's', 'c'],
      'c' => <String>['c'],
      'o' || 'v' || 'p' => <String>['view'],
      _ => <String>['d', 's', 'c'],
    };
  }

  /// Finds the deepest parsed element that contains [path].
  ShareProtocolElement? elementForPath(String path) {
    ShareProtocolElement? best;
    for (final entry in elementsByPath.entries) {
      if (path == entry.key || path.startsWith('${entry.key}/')) {
        if (best == null || entry.key.length > best.path.length) {
          best = entry.value;
        }
      }
    }
    return best;
  }
}
