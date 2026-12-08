import 'dart:typed_data';

import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';
import 'package:ssb_runner/platform/audio/noise_bed_renderer_base.dart';
import 'package:ssb_runner/platform/compute/compute_pool.dart';

/// Native renderer: the 30 s bed is synthesised in the shared worker pool
/// instead of blocking the UI isolate.
class NativeNoiseBedRenderer implements NoiseBedRenderer {
  const NativeNoiseBedRenderer();

  @override
  bool get rendersOffMainThread => true;

  @override
  Future<NoiseBedRenderResult> render(
    SsbSimConfig config,
    Duration duration, {
    bool Function()? isAudioActive,
  }) async {
    final outcome = await computePool.execute(
      () => _renderOffThread(config, duration.inMilliseconds),
    );
    return NoiseBedRenderResult(
      pcm: outcome.$1,
      rms: outcome.$2,
      offMainThread: true,
    );
  }
}

(Uint8List, double) _renderOffThread(SsbSimConfig config, int durationMs) {
  final pcm = SsbBasebandSimulator(
    config,
  ).renderLoopPcm(Duration(milliseconds: durationMs));
  return (pcm, pcmRms(pcm));
}

NoiseBedRenderer createNoiseBedRenderer() => const NativeNoiseBedRenderer();
