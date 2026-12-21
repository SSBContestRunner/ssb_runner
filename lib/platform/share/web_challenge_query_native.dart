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

/// A new `#share=` fragment captured by the browser shell before Flutter starts.
class WebShareFragment {
  const new({this.raw, this.conflict = false});

  static const WebShareFragment absent = WebShareFragment();

  final String? raw;
  final bool conflict;

  bool get present => raw != null || conflict;
}

/// Native builds never receive a browser `#share=` fragment.
WebShareFragment takeWebShareFragment() => WebShareFragment.absent;

/// Native builds have no browser URL cleanup to confirm.
void confirmWebShareFragment() {}
