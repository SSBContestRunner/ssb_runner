import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';

void main() {
  test('worker JSON round-trip preserves the simulator config', () {
    const config = SsbSimConfig(
      sampleRate: 24000,
      blockSize: 256,
      sideband: SsbSideband.lsb,
      lowHz: 250.0,
      bandwidthHz: 2600.0,
      noiseFloorRms: 0.13,
      qrnDb: 1.5,
      qrnRate: 5.5,
      qrnSigma: 1.4,
      qrnTauFast: 0.002,
      qrnTauSlow: 0.011,
      qrnSlowWeight: 0.4,
      cwDb: -1.5,
      cwFreqHz: 700.0,
      cwWpm: 21.0,
      cwIntermittent: false,
      hetDb: -6.0,
      hetFreqHz: 900.0,
      rttyDb: -5.0,
      rttyMarkHz: 2125.0,
      rttySpaceHz: 2295.0,
      rttyIntermittent: false,
      voiceDb: -2.0,
      voiceOffsetHz: -150.0,
      voiceTurnPauses: false,
      adjDb: 34.0,
      adjOffsetHz: 4200.0,
      adjLeakDb: 33.0,
      adjLeakOffsetHz: 420.0,
      splatterDb: -4.0,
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
