import 'package:ssb_runner/training/share_payload.dart';

/// Result of consuming `?challenge=` from the browser URL.
class WebChallengeQuery {
  const new({required this.present, this.payload, this.raw});

  static const WebChallengeQuery absent = WebChallengeQuery(present: false);

  final bool present;
  final SharePayload? payload;

  /// Original query text, preserved for read-only protocol diagnostics.
  final String? raw;
}

/// Native builds have no `?challenge=` query string to consume.
WebChallengeQuery takeWebChallengeQuery() => WebChallengeQuery.absent;
