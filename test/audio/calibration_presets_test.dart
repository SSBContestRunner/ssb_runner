import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';
import 'package:ssb_runner/audio/ssb_passband.dart';

/// Difficulty-level configs matching `SsbChannelSession.simConfigFor` for the
/// parameters that affect calibration (passband + QRN + voice layers).
const Map<String, SsbSimConfig> _configs = <String, SsbSimConfig>{
  'beginner': SsbSimConfig(qrnDb: -6, qrnRate: 1.5),
  'standard': SsbSimConfig(
    qrnDb: 0,
    qrnRate: 3.5,
    hetDb: -9,
    cwDb: -5,
    voiceDb: -5,
    adjDb: 28,
  ),
  'advanced': SsbSimConfig(
    qrnDb: 2,
    qrnRate: 5.5,
    hetDb: -6,
    cwDb: -1.5,
    rttyDb: -5.5,
    voiceDb: -2,
    adjDb: 34,
  ),
};

void main() {
  group('preset calibration constants match a live measurement', () {
    for (final entry in _configs.entries) {
      test(entry.key, () {
        final live = _snapshot(entry.value, presets: false);
        final preset = _snapshot(entry.value, presets: true);

        expect(preset.keys, live.keys);
        for (final key in live.keys) {
          expect(
            preset[key],
            closeTo(live[key]!, 1e-6),
            reason: '$key drifted from the shipped preset',
          );
        }
      });
    }
  });

  test('passband shaper gain preset matches a live measurement', () {
    SsbNoiseShaper.debugSetPresetsEnabled(enabled: false);
    SsbNoiseShaper.debugClearGainCache();
    final live = SsbNoiseShaper().debugGain;

    SsbNoiseShaper.debugSetPresetsEnabled(enabled: true);
    SsbNoiseShaper.debugClearGainCache();
    final preset = SsbNoiseShaper().debugGain;

    expect(preset, closeTo(live, 1e-6));
  });

  test('time-budgeted render is byte-identical to the sync render', () async {
    const config = SsbSimConfig(
      qrnDb: 0,
      qrnRate: 3.5,
      hetDb: -9,
      cwDb: -5,
      voiceDb: -5,
      adjDb: 28,
    );
    const duration = Duration(milliseconds: 1500);

    final sync = SsbBasebandSimulator(config).renderLoopPcm(duration);
    final sliced = await SsbBasebandSimulator(
      config,
    ).renderLoopPcmAsync(duration, budget: const Duration(microseconds: 200));

    expect(sliced, sync);
  });
}

Map<String, double> _snapshot(
  SsbSimConfig config, {
  required bool presets,
}) {
  debugSetSsbCalibrationPresets(enabled: presets);
  debugClearSsbCalibrationCaches();
  final snapshot = debugSsbCalibrationSnapshot(config);
  debugSetSsbCalibrationPresets(enabled: true);
  return snapshot;
}
