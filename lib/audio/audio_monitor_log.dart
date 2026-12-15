import 'package:ssb_runner/audio/audio_alert_state.dart';
import 'package:ssb_runner/logging/app_logger.dart';

/// Diagnostic logging of the audio output monitor.
///
/// Owns the "log once per streak" flags so the monitor itself carries no
/// logging state: a permanently slow platform or a permanently downgraded probe
/// must not turn into a log flood (design §5 H).
class AudioMonitorLog {
  new();

  bool _unknownLogged = false;
  bool _firstReadingLogged = false;
  bool _slowSampleLogged = false;

  /// Records the first reading at debug level.
  ///
  /// Not a periodic log: only the first usable sample is recorded, and it is
  /// invisible unless verbose logging is on. It is the fastest way to tell
  /// "the platform answered" from "the probe silently degrades".
  void reportFirstReading(AudioOutputStatus status) {
    if (_firstReadingLogged) return;
    _firstReadingLogged = true;
    log.debug(
      'audio output first reading',
      tag: 'audio.monitor',
      fields: <String, Object?>{
        'volume': status.volume,
        'muted': status.muted,
        'device': status.deviceName,
        'source': status.source.name,
      },
    );
  }

  /// Records an alert-state change once per transition.
  void reportTransition(
    AudioAlertReason from,
    AudioAlertReason to,
    AudioOutputStatus status,
  ) {
    final fields = <String, Object?>{
      'from': from.name,
      'to': to.name,
      'volume': status.volume,
      'muted': status.muted,
      'device': status.deviceName,
      'source': status.source.name,
    };
    if (to == AudioAlertReason.engineDown || to == AudioAlertReason.noDevice) {
      log.warn('audio output alert', tag: 'audio.monitor', fields: fields);
      return;
    }
    log.info(
      'audio output state changed',
      tag: 'audio.monitor',
      fields: fields,
    );
  }

  /// `unknown` is a confidence drop, not a fault: log the first degradation
  /// once so the fallback is visible in diagnostics without flooding.
  void reportUnknownOnce(AudioOutputStatus status) {
    if (status.source == AudioProbeSource.error ||
        status.source == AudioProbeSource.unsupported) {
      if (_unknownLogged) return;
      _unknownLogged = true;
      log.info(
        'audio output probe unavailable',
        tag: 'audio.monitor',
        fields: <String, Object?>{'source': status.source.name},
      );
      return;
    }
    _unknownLogged = false;
  }

  /// Records a sample that ran over budget on either leg.
  ///
  /// Logged once per slow streak rather than every time, so a permanently slow
  /// platform cannot turn into a log flood (design §5 H).
  void reportSampleTiming({
    required Duration post,
    required Duration platform,
    required Duration postBudget,
    required Duration? platformBudget,
  }) {
    final postSlow = post >= postBudget;
    final platformSlow = platformBudget != null && platform >= platformBudget;
    if (!postSlow && !platformSlow) {
      _slowSampleLogged = false;
      return;
    }
    if (_slowSampleLogged) return;
    _slowSampleLogged = true;
    log.warn(
      'audio output sample was slow',
      tag: 'audio.monitor',
      fields: <String, Object?>{
        'elapsedMs': post.inMicroseconds / 1000,
        'platformMs': platform.inMicroseconds / 1000,
        'thresholdMs': postBudget.inMilliseconds,
        'platformThresholdMs': platformBudget?.inMilliseconds,
      },
    );
  }
}
