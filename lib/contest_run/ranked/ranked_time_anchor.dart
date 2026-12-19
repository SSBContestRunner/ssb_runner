import 'dart:math' as math;

import 'package:leaderboard_core/leaderboard_core.dart';

/// Machine reasons a start response cannot be mapped onto the monotonic clock.
enum RankedTimeAnchorError {
  negativeRoundTrip,
  negativePrecision,
  invalidServerTime,
}

/// Typed failure thrown when a start sample is internally inconsistent.
class RankedTimeAnchorException implements Exception {
  const new(this.error, [this.message = '']);

  final RankedTimeAnchorError error;
  final String message;

  @override
  String toString() =>
      'RankedTimeAnchorException(${error.name}'
      '${message.isEmpty ? '' : ': $message'})';
}

/// Server timestamps carried by the `start` response.
class RankedServerStart {
  const new({required this.startedAt, required this.serverNow});

  /// Server `startedAt` (Unix ms), the origin of every event `atMs`.
  final int startedAt;

  /// Server time sampled while producing the `start` response.
  final int serverNow;
}

/// Local monotonic readings around one `start` round trip.
class RankedMonotonicSample {
  const new({required this.sendMonoMs, required this.recvMonoMs});

  /// Reading taken immediately before sending `start`.
  final int sendMonoMs;

  /// Reading taken after reading the `start` response body.
  final int recvMonoMs;
}

/// Maps the server `startedAt` anchor onto the local monotonic clock (R7).
///
/// The `start` response carries `startedAt` and `serverNow`. The client sends
/// the request at [sendMonoMs] and receives the full response at
/// [recvMonoMs], both from the same process monotonic clock. Assuming the
/// server sampled `serverNow` at the round-trip midpoint:
///
/// * `rttMs = recvMonoMs - sendMonoMs`
/// * `midpointMonoMs = sendMonoMs + rttMs ~/ 2`
/// * `localAnchorMs = midpointMonoMs - (serverNow - startedAt)`
/// * `uncertaintyMs = (rttMs + 1) ~/ 2 + timerPrecisionMs`
///
/// An event observed at `monoMs` maps to `atMs = monoMs - localAnchorMs`
/// (clamped to zero by [atMsFor]). The estimate is symmetric: the true anchor
/// lies within `localAnchorMs ± uncertaintyMs`. When [withinTolerance] is false
/// (`uncertaintyMs > kClockToleranceMs`) the client must stop and abandon
/// instead of submitting a timeline that cannot be proven self-consistent.
class RankedTimeAnchor {
  new({
    required this.server,
    required this.monotonic,
    this.timerPrecisionMs = 0,
  }) : rttMs = monotonic.recvMonoMs - monotonic.sendMonoMs {
    _validate(this);
  }

  final RankedServerStart server;
  final RankedMonotonicSample monotonic;

  /// Extra timer resolution budget in milliseconds (non-negative).
  final int timerPrecisionMs;

  /// Measured round-trip time in milliseconds.
  final int rttMs;

  /// Server `startedAt` (Unix ms), the origin of every event `atMs`.
  int get startedAt => server.startedAt;

  /// Server time sampled while producing the `start` response.
  int get serverNow => server.serverNow;

  /// Local monotonic reading taken immediately before sending `start`.
  int get sendMonoMs => monotonic.sendMonoMs;

  /// Local monotonic reading taken after reading the `start` response body.
  int get recvMonoMs => monotonic.recvMonoMs;

  /// Midpoint of the request/response interval on the monotonic clock.
  int get midpointMonoMs => sendMonoMs + rttMs ~/ 2;

  /// Monotonic time corresponding to the server's `startedAt`.
  int get localAnchorMs => midpointMonoMs - (serverNow - startedAt);

  /// Symmetric error budget of the anchor estimate.
  int get uncertaintyMs => (rttMs + 1) ~/ 2 + timerPrecisionMs;

  /// Whether the anchor error budget fits the server clock tolerance.
  bool get withinTolerance => uncertaintyMs <= kClockToleranceMs;

  /// Unclamped elapsed milliseconds since the server `startedAt` estimate.
  int elapsedAt(int monoNowMs) => monoNowMs - localAnchorMs;

  /// Event timestamp for [monoMs], clamped to zero at the origin.
  int atMsFor(int monoMs) => math.max(0, elapsedAt(monoMs));

  /// Monotonic time corresponding to a server timestamp [serverMs].
  ///
  /// Used to translate `expiresAt` into a local monotonic retry deadline.
  int monoMsForServerMs(int serverMs) => localAnchorMs + (serverMs - startedAt);

  /// Whether the first question can be served at [monoNowMs].
  ///
  /// Both the midpoint estimate and its worst-case upper bound
  /// (`elapsed + uncertainty`) must lie in `[0, kFirstServedMaxMs]`, so the
  /// reported first `served.atMs` stays inside the 65-second window even at
  /// the edge of the uncertainty budget.
  bool canServeFirstQuestion(int monoNowMs) {
    final elapsed = elapsedAt(monoNowMs);
    return elapsed >= 0 && elapsed + uncertaintyMs <= kFirstServedMaxMs;
  }
}

void _validate(RankedTimeAnchor anchor) {
  if (anchor.rttMs < 0) {
    throw const RankedTimeAnchorException(
      RankedTimeAnchorError.negativeRoundTrip,
      'recvMonoMs must not precede sendMonoMs',
    );
  }
  if (anchor.timerPrecisionMs < 0) {
    throw const RankedTimeAnchorException(
      RankedTimeAnchorError.negativePrecision,
      'timerPrecisionMs must be non-negative',
    );
  }
  if (anchor.startedAt < 0 || anchor.serverNow < anchor.startedAt) {
    throw const RankedTimeAnchorException(
      RankedTimeAnchorError.invalidServerTime,
      'serverNow must not precede startedAt',
    );
  }
}
