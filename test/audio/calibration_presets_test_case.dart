import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';
import 'package:ssb_runner/audio/ssb_passband.dart';

/// Difficulty-level configs matching `SsbChannelSession.simConfigFor` for the
/// parameters that affect calibration (passband + QRN + voice layers).
const SsbQrmConfig _standardQrm = SsbQrmConfig(
  cw: SsbCwQrmConfig(db: -5),
  heterodyne: SsbHeterodyneConfig(db: -9),
  voice: SsbVoiceQrmConfig(db: -5),
);

const Map<String, SsbSimConfig> _configs = <String, SsbSimConfig>{
  'beginner': SsbSimConfig(
    qrn: SsbQrnConfig(sferic: SsbSfericConfig(db: -6, rate: 1.5)),
  ),
  'standard': SsbSimConfig(
    qrn: SsbQrnConfig(sferic: SsbSfericConfig(rate: 3.5)),
    qrm: _standardQrm,
    output: SsbOutputConfig(adjacent: SsbAdjacentQrmConfig(db: 28)),
  ),
  'advanced': SsbSimConfig(
    qrn: SsbQrnConfig(sferic: SsbSfericConfig(db: 2, rate: 5.5)),
    qrm: SsbQrmConfig(
      cw: SsbCwQrmConfig(db: -1.5),
      heterodyne: SsbHeterodyneConfig(db: -6),
      rtty: SsbRttyQrmConfig(db: -5.5),
      voice: SsbVoiceQrmConfig(db: -2),
    ),
    output: SsbOutputConfig(adjacent: SsbAdjacentQrmConfig(db: 34)),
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
      qrn: SsbQrnConfig(sferic: SsbSfericConfig(rate: 3.5)),
      qrm: _standardQrm,
      output: SsbOutputConfig(adjacent: SsbAdjacentQrmConfig(db: 28)),
    );
    const duration = Duration(milliseconds: 1500);

    final sync = SsbBasebandSimulator(config).renderLoopPcm(duration);
    final sliced = await SsbBasebandSimulator(
      config,
    ).renderLoopPcmAsync(duration, budget: const Duration(microseconds: 200));

    expect(sliced, sync);
  });
}

Map<String, double> _snapshot(SsbSimConfig config, {required bool presets}) {
  debugSetSsbCalibrationPresets(enabled: presets);
  debugClearSsbCalibrationCaches();
  final snapshot = debugSsbCalibrationSnapshot(config);
  debugSetSsbCalibrationPresets(enabled: true);
  return snapshot;
}
