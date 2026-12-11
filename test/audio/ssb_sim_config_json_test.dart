import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';

void main() {
  test('worker JSON round-trip preserves the simulator config', () {
    const config = SsbSimConfig(
      sideband: SsbSideband.lsb,
      lowHz: 250,
      bandwidthHz: 2600,
      noiseFloorRms: 0.13,
      qrnDb: 1.5,
      qrnRate: 5.5,
      qrnSigma: 1.4,
      qrnTauFast: 0.002,
      qrnTauSlow: 0.011,
      qrnSlowWeight: 0.4,
      cwDb: -1.5,
      cwWpm: 21,
      cwIntermittent: false,
      hetDb: -6,
      hetFreqHz: 900,
      rttyDb: -5,
      rttyIntermittent: false,
      voiceDb: -2,
      voiceOffsetHz: -150,
      voiceTurnPauses: false,
      adjDb: 34,
      adjOffsetHz: 4200,
      adjLeakDb: 33,
      adjLeakOffsetHz: 420,
      splatterDb: -4,
      seed: 0x1234,
      seamFadeMs: 180,
      peakCeiling: 0.88,
      enableAgc: true,
    );

    final decoded =
        jsonDecode(jsonEncode(config.toJson())) as Map<String, dynamic>;
    final restored = SsbSimConfig.fromJson(decoded);

    expect(restored.toJson(), config.toJson());
    expect(restored.highHz, config.highHz);
  });
}
