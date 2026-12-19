import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/audio_alert_state.dart';

void main() {
  group('AudioOutputStatus.toString', () {
    test('reports every reading and its source', () {
      const status = AudioOutputStatus(
        device: AudioOutputDevice(
          hasDevice: true,
          deviceName: 'MacBook Pro Speakers',
        ),
        volume: 0.4,
        muted: false,
        source: AudioProbeSource.wasapi,
      );

      final text = status.toString();
      expect(text, contains('hasDevice: true'));
      expect(text, contains('MacBook Pro Speakers'));
      expect(text, contains('volume: 0.4'));
      expect(text, contains('muted: false'));
      expect(text, contains('wasapi'));
    });

    test('shows the unknown fields of a failed read as null', () {
      final text = AudioOutputStatus.unknown.toString();

      expect(text, contains('hasDevice: null'));
      expect(text, contains('device: null'));
      expect(text, contains('volume: null'));
      expect(text, contains('unsupported'));
      expect(AudioOutputStatus.unknown.isUnknown, isTrue);
    });
  });

  group('AudioMonitorSnapshot', () {
    const snapshot = AudioMonitorSnapshot(
      output: AudioOutputStatus(
        volume: 0.04,
        muted: false,
        device: AudioOutputDevice(deviceName: 'Speakers'),
        source: AudioProbeSource.coreAudio,
      ),
      reason: AudioAlertReason.low,
      windowVisible: false,
    );

    test('value equality covers every field', () {
      expect(
        snapshot,
        const AudioMonitorSnapshot(
          output: AudioOutputStatus(
            volume: 0.04,
            muted: false,
            device: AudioOutputDevice(deviceName: 'Speakers'),
            source: AudioProbeSource.coreAudio,
          ),
          reason: AudioAlertReason.low,
          windowVisible: false,
        ),
      );
      expect(snapshot == AudioMonitorSnapshot.initial, isFalse);
      expect(
        snapshot ==
            const AudioMonitorSnapshot(
              output: AudioOutputStatus(
                volume: 0.04,
                muted: false,
                device: AudioOutputDevice(deviceName: 'Speakers'),
                source: AudioProbeSource.coreAudio,
              ),
              reason: AudioAlertReason.low,
            ),
        isFalse,
        reason: 'window visibility is part of the identity',
      );
      expect(
        snapshot ==
            const AudioMonitorSnapshot(
              output: AudioOutputStatus(
                volume: 0.04,
                muted: false,
                device: AudioOutputDevice(deviceName: 'Speakers'),
                source: AudioProbeSource.coreAudio,
              ),
              reason: AudioAlertReason.low,
              windowVisible: false,
              disabled: true,
            ),
        isFalse,
        reason: 'the disabled flag is part of the identity',
      );
    });

    test('equal snapshots share a hash code and collapse in a set', () {
      const copy = AudioMonitorSnapshot(
        output: AudioOutputStatus(
          volume: 0.04,
          muted: false,
          device: AudioOutputDevice(deviceName: 'Speakers'),
          source: AudioProbeSource.coreAudio,
        ),
        reason: AudioAlertReason.low,
        windowVisible: false,
      );

      expect(snapshot.hashCode, copy.hashCode);
      final deduped = <AudioMonitorSnapshot>{}
        ..add(snapshot)
        ..add(copy);
      expect(deduped, hasLength(1));
      expect(
        snapshot.hashCode,
        isNot(AudioMonitorSnapshot.initial.hashCode),
        reason: 'different states must not collide in practice',
      );
    });

    test('toString names the reason and the device', () {
      final text = snapshot.toString();

      expect(text, contains('reason: low'));
      expect(text, contains('volume: 0.04'));
      expect(text, contains('device: Speakers'));
      expect(text, contains('visible: false'));
      expect(text, contains('disabled: false'));
    });

    test('hasAlert is only false for the healthy reason', () {
      expect(AudioMonitorSnapshot.initial.hasAlert, isFalse);
      for (final reason in AudioAlertReason.values) {
        expect(
          AudioMonitorSnapshot(reason: reason).hasAlert,
          reason != AudioAlertReason.none,
          reason: '${reason.name} alert flag',
        );
      }
    });
  });
}
