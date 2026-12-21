import 'package:ssb_runner/training/share_protocol/share_json_lexer.dart';
import 'package:ssb_runner/training/share_protocol/share_json_node.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_codec.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_environment.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_legacy.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_limits.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_reader_new.dart';

/// Public entry point for reading new and historical share messages.
abstract final class ShareProtocolReader {
  /// Decodes and parses one raw token.
  static ShareProtocolResult readToken(
    String token, {
    ShareProtocolEnvironment? environment,
    String? markerVersion,
    String? inputKind,
  }) {
    final env = environment ?? ShareProtocolEnvironment.firstPhaseReader();
    if (token.length > ShareProtocolLimits.tokenAsciiChars) {
      return shareProtocolFatal(
        token,
        inputKind,
        'limit',
        message: 'Token exceeds 1024 characters.',
      );
    }
    try {
      return _ReadRun(token, inputKind, markerVersion, env).run();
    } on _ReadAbort catch (abort) {
      return abort.result;
    }
  }
}

class _ReadRun {
  new(this.token, this.inputKind, this.markerVersion, this.environment);

  final String token;
  final String? inputKind;
  final String? markerVersion;
  final ShareProtocolEnvironment environment;
  List<ShareJsonIssue> _issues = const <ShareJsonIssue>[];

  ShareProtocolResult run() {
    final envelope = _decode();
    final root = _parse(envelope.rawJson);
    final versionNode = root.field('v');
    final hasV = versionNode != null;
    if (_isBadVersionNode(versionNode)) {
      _abort('envelope', 'Bad v marker.');
    }
    if (!_markerMatches(root, versionNode)) {
      _abort('marker', 'Marker does not match root version.');
    }
    final rootHasE = root.field('e') != null;
    if (rootHasE && hasV) {
      _abort('marker', 'Root contains both new and legacy markers.');
    }
    if (!rootHasE) return _readLegacy(root, versionNode);
    return readNewShareProtocol(
      (token: token, inputKind: inputKind),
      (root: root, issues: _issues, env: environment),
    );
  }

  ShareProtocolEnvelope _decode() {
    try {
      return ShareProtocolCodec.decodeToken(token);
    } on ShareProtocolEnvelopeException catch (error) {
      _abort(error.reason, 'Envelope could not be decoded.');
    }
  }

  ShareJsonNode _parse(String rawJson) {
    final lexer = ShareJsonLexer(rawJson);
    try {
      final root = lexer.parseDocument();
      _issues = lexer.issues;
      return root;
    } on ShareJsonFatal catch (error) {
      _abort(error.reason, 'JSON document is not a valid object.');
    }
  }

  bool _markerMatches(ShareJsonNode root, ShareJsonNode? versionNode) {
    final marker = markerVersion;
    if (marker == null) return true;
    final rootHasE = root.field('e') != null;
    final expected = marker == 'v2' ? 2 : 1;
    if (marker == 'new') return rootHasE && versionNode == null;
    return versionNode != null &&
        versionNode.kind == ShareJsonKind.number &&
        versionNode.intValue == expected &&
        !rootHasE;
  }

  bool _isBadVersionNode(ShareJsonNode? versionNode) {
    if (versionNode == null) return false;
    return versionNode.kind == ShareJsonKind.number &&
        versionNode.intValue == null;
  }

  ShareProtocolResult _readLegacy(
    ShareJsonNode root,
    ShareJsonNode? versionNode,
  ) {
    if (versionNode == null ||
        versionNode.kind != ShareJsonKind.number ||
        versionNode.intValue == null) {
      _abort('envelope', 'Missing protocol marker.');
    }
    final raw = shareRawFromJsonNode(root);
    return ShareLegacyAdapter.fromRaw(raw, markerVersion: markerVersion)
      ..token = token
      ..inputKind = inputKind;
  }

  Never _abort(String reason, String message) {
    throw _ReadAbort(
      shareProtocolFatal(token, inputKind, reason, message: message),
    );
  }
}

class _ReadAbort implements Exception {
  new(this.result);

  final ShareProtocolResult result;
}
