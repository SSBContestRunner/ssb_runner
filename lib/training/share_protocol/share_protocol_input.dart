import 'dart:convert';

import 'package:ssb_runner/training/share_protocol/share_protocol_environment.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_limits.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_reader.dart';

final RegExp _bareToken = RegExp(r'^[A-Za-z0-9_-]+$');
final RegExp _markerPattern = RegExp(
  'SSB-SHARE:([A-Za-z0-9_-]+)|SSB-CHALLENGE-v([12]):([A-Za-z0-9_-]+)',
);
final RegExp _urlPattern = RegExp(r'https?://[^\s]+');

class _Candidate {
  new(this.position, this.token, this.marker, this.isUrl);
  final int position;
  final String token;
  final String marker;
  final bool isUrl;
}

/// Extracts and reads tokens from URLs, text reports and paste input.
abstract final class ShareProtocolInputReader {
  /// Reads a share URL with fragment or legacy query payload.
  static ShareProtocolResult readUrl(
    String url, {
    ShareProtocolEnvironment? environment,
  }) {
    final env = environment ?? ShareProtocolEnvironment.firstPhaseReader();
    final hashIndex = url.indexOf('#');
    final fragment = hashIndex < 0 ? '' : url.substring(hashIndex + 1);
    final beforeHash = hashIndex < 0 ? url : url.substring(0, hashIndex);
    final questionIndex = beforeHash.indexOf('?');
    final query = questionIndex < 0
        ? ''
        : beforeHash.substring(questionIndex + 1);
    final payloads = <_UrlPayload>[];
    _collectFragmentPayloads(fragment, payloads);
    _collectQueryPayloads(query, payloads);
    if (payloads.isEmpty) {
      return _unreadable(
        'envelope',
        ShareProtocolLimits.operationKeys,
        forward: false,
      );
    }
    if (payloads.length > 1) {
      return _unreadable(
        'conflict',
        ShareProtocolLimits.operationKeys,
        forward: false,
      );
    }
    final payload = payloads.single;
    return ShareProtocolReader.readToken(
      payload.token,
      environment: env,
      markerVersion: payload.marker,
      inputKind: 'url',
    );
  }

  /// Reads free text containing marked candidates or one bare token.
  static ShareProtocolResult readText(
    String text, {
    ShareProtocolEnvironment? environment,
  }) {
    final env = environment ?? ShareProtocolEnvironment.firstPhaseReader();
    final trimmed = text.trim();
    if (_looksLikeUrl(trimmed)) {
      return readUrl(trimmed, environment: env);
    }
    final candidates = _textCandidates(text);
    if (candidates.isEmpty) {
      if (_bareToken.hasMatch(trimmed) && trimmed.isNotEmpty) {
        return ShareProtocolReader.readToken(
          trimmed,
          environment: env,
          inputKind: 'bare',
        );
      }
      return _unreadable(
        'envelope',
        ShareProtocolLimits.operationKeys,
        forward: false,
      );
    }
    ShareProtocolResult? firstFailure;
    for (final candidate in candidates) {
      final result = _readCandidate(candidate, env);
      if (result.readable) return result;
      firstFailure ??= result;
    }
    return firstFailure ??
        _unreadable(
          'envelope',
          ShareProtocolLimits.operationKeys,
          forward: false,
        );
  }

  /// Reads pasted input with size and candidate limits.
  static ShareProtocolResult readPaste(
    String text, {
    ShareProtocolEnvironment? environment,
  }) {
    final env = environment ?? ShareProtocolEnvironment.firstPhaseReader();
    final byteLength = utf8.encode(text).length;
    if (byteLength > ShareProtocolLimits.pasteTextBytes) {
      return _unreadable(
        'limit',
        ShareProtocolLimits.operationKeys,
        forward: false,
      );
    }
    final candidates = _textCandidates(text);
    final trimmed = text.trim();
    final count = candidates.isNotEmpty
        ? candidates.length
        : (_bareToken.hasMatch(trimmed) && trimmed.isNotEmpty ? 1 : 0);
    if (count > ShareProtocolLimits.pasteCandidates) {
      return _unreadable('limit', const <String>[], forward: true);
    }
    return readText(text, environment: env);
  }

  static ShareProtocolResult _readCandidate(
    _Candidate candidate,
    ShareProtocolEnvironment env,
  ) {
    if (candidate.isUrl) return readUrl(candidate.token, environment: env);
    return ShareProtocolReader.readToken(
      candidate.token,
      environment: env,
      markerVersion: candidate.marker,
      inputKind: 'text',
    );
  }

  static void _collectFragmentPayloads(
    String fragment,
    List<_UrlPayload> payloads,
  ) {
    for (final part in fragment.split('&')) {
      if (part.isEmpty) continue;
      final eq = part.indexOf('=');
      if (eq <= 0) continue;
      final key = part.substring(0, eq);
      final value = part.substring(eq + 1);
      final marker = switch (key) {
        's' || 'share' => 'new',
        'v1' || 'v2' => key,
        _ => null,
      };
      if (marker == null) continue;
      payloads.add(_UrlPayload(value, marker));
    }
  }

  static void _collectQueryPayloads(String query, List<_UrlPayload> payloads) {
    for (final part in query.split('&')) {
      if (part.isEmpty) continue;
      final eq = part.indexOf('=');
      if (eq <= 0) continue;
      final key = part.substring(0, eq);
      if (key != 'challenge') continue;
      final value = part.substring(eq + 1);
      final colon = value.indexOf(':');
      final marker = value.substring(0, colon);
      final token = colon < 0 ? '' : value.substring(colon + 1);
      payloads.add(_UrlPayload(token, marker));
    }
  }

  static List<_Candidate> _textCandidates(String text) {
    final found = <_Candidate>[];
    for (final match in _markerPattern.allMatches(text)) {
      final share = match.group(1);
      if (share != null) {
        found.add(_Candidate(match.start, share, 'new', false));
        continue;
      }
      final version = match.group(2)!;
      found.add(_Candidate(match.start, match.group(3)!, 'v$version', false));
    }
    for (final match in _urlPattern.allMatches(text)) {
      final raw = match.group(0)!;
      if (_isCandidateUrl(raw)) {
        found.add(_Candidate(match.start, raw, '', true));
      }
    }
    found.sort((a, b) => a.position.compareTo(b.position));
    final seen = <String>{};
    final distinct = <_Candidate>[];
    for (final candidate in found) {
      final key = '${candidate.marker}:${candidate.token}';
      if (seen.add(key)) distinct.add(candidate);
    }
    return distinct;
  }

  static bool _isCandidateUrl(String raw) {
    return _hasShareFragment(raw) || raw.contains('?challenge=');
  }

  static bool _hasShareFragment(String raw) {
    return _hasShortShareFragment(raw) ||
        raw.contains('#share=') ||
        raw.contains('#v2=');
  }

  static bool _hasShortShareFragment(String raw) {
    return raw.contains('#s=') || raw.contains('#v1=');
  }

  static bool _looksLikeUrl(String text) {
    return (text.startsWith('http://') || text.startsWith('https://')) &&
        !text.contains(RegExp(r'\s'));
  }

  static ShareProtocolResult _unreadable(
    String reason,
    List<String> affected, {
    required bool forward,
  }) {
    final diag = ShareProtocolDiagnostic('/', reason, affected)
      ..invalidates = true;
    return ShareProtocolResult()
      ..format = 'unreadable'
      ..diagnostics = <ShareProtocolDiagnostic>[diag]
      ..operations = <String, String>{
        for (final key in ShareProtocolLimits.operationKeys)
          key: ShareProtocolLimits.notApplicable,
      }
      ..canForward = forward;
  }
}

class _UrlPayload {
  new(this.token, this.marker);
  final String token;
  final String marker;
}
