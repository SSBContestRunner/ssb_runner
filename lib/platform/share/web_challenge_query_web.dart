import 'package:ssb_runner/training/share_payload.dart';
import 'package:web/web.dart' as web;

/// Result of consuming `?challenge=` from the browser URL.
class WebChallengeQuery {
  const new({required this.present, this.payload, this.raw});

  static const WebChallengeQuery absent = WebChallengeQuery(present: false);

  final bool present;
  final SharePayload? payload;

  /// Original query text, preserved for read-only protocol diagnostics.
  final String? raw;
}

/// Reads `?challenge=v1:...` once at startup and removes it from the address
/// bar, so a refresh cannot re-arm the same challenge (design §6.3).
WebChallengeQuery takeWebChallengeQuery() {
  final uri = Uri.base;
  if (!uri.queryParameters.containsKey('challenge')) {
    return WebChallengeQuery.absent;
  }
  final raw = uri.queryParameters['challenge'] ?? '';

  final remaining = Map<String, String>.of(uri.queryParameters)
    ..remove('challenge');
  final next = uri.replace(
    queryParameters: remaining.isEmpty ? null : remaining,
  );
  web.window.history.replaceState(null, '', next.toString());

  if (raw.trim().isEmpty) {
    return const WebChallengeQuery(present: true);
  }
  return WebChallengeQuery(
    present: true,
    payload: SharePayload.tryExtract(raw),
    raw: raw,
  );
}
