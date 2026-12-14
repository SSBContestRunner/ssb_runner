import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';

void main() {
  test('worker JSON round-trip preserves the simulator config', () {
    const config = SsbSimConfig(
      receiver: SsbReceiverConfig(
        session: SsbSessionConfig(sideband: SsbSideband.lsb, seed: 0x1234),
        passband: SsbPassbandConfig(
          lowHz: 250,
          bandwidthHz: 2600,
          noiseFloorRms: 0.13,
        ),
      ),
      qrn: SsbQrnConfig(
        sferic: SsbSfericConfig(db: 1.5, rate: 5.5, sigma: 1.4),
        decay: SsbSfericDecayConfig(
          tauFast: 0.002,
          tauSlow: 0.011,
          slowWeight: 0.4,
        ),
      ),
      qrm: SsbQrmConfig(
        cw: SsbCwQrmConfig(db: -1.5, wpm: 21, intermittent: false),
        heterodyne: SsbHeterodyneConfig(db: -6, freqHz: 900),
        rtty: SsbRttyQrmConfig(db: -5, intermittent: false),
        voice: SsbVoiceQrmConfig(db: -2, offsetHz: -150, turnPauses: false),
      ),
      output: SsbOutputConfig(
        adjacent: SsbAdjacentQrmConfig(
          db: 34,
          offsetHz: 4200,
          leakDb: 33,
          leakOffsetHz: 420,
        ),
        guard: SsbOutputGuardConfig(
          splatterDb: -4,
          seamFadeMs: 180,
          peakCeiling: 0.88,
          enableAgc: true,
        ),
      ),
    );

    final decoded =
        jsonDecode(jsonEncode(config.toJson())) as Map<String, dynamic>;
    final restored = SsbSimConfig.fromJson(decoded);

    expect(restored.toJson(), config.toJson());
    expect(restored.highHz, config.highHz);
  });
}
