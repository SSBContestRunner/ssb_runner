import 'dart:async';

import 'package:ssb_runner/audio/audio_alert_state.dart';

/// Reads the system output state once.
///
/// Implementations must never throw: a platform that cannot answer returns an
/// [AudioOutputStatus] with `null` fields, which the adjudicator treats as
/// `unknown` (design §4.2.2).
abstract interface class AudioOutputProbe {
  /// Whether [events] can deliver change notifications.
  bool get supportsEvents;

  /// Wake-up notifications. The value is irrelevant; the monitor always
  /// re-reads through [read] so both paths share one code path.
  Stream<void> get events;

  Future<AudioOutputStatus> read();

  Future<void> dispose();
}

/// No platform probe available: everything is `unknown`, so no badge.
class UnsupportedAudioOutputProbe implements AudioOutputProbe {
  const new();

  @override
  bool get supportsEvents => false;

  @override
  Stream<void> get events => const Stream<void>.empty();

  @override
  Future<AudioOutputStatus> read() async => AudioOutputStatus.unknown;

  @override
  Future<void> dispose() async {}
}
