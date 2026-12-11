import 'package:ssb_runner/training/share_payload.dart';

/// Result of consuming `?challenge=` from the browser URL.
class WebChallengeQuery {
  const WebChallengeQuery({required this.present, this.payload});

  static const WebChallengeQuery absent = WebChallengeQuery(present: false);

  final bool present;
  final SharePayload? payload;
}

/// Native builds have no `?challenge=` query string to consume.
WebChallengeQuery takeWebChallengeQuery() => WebChallengeQuery.absent;
