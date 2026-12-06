import 'dart:typed_data';

import 'package:ssb_runner/audio/ssb_baseband_sim.dart';

/// One rendered receiver floor, ready to be wrapped in a looping WAV.
class NoiseBedRenderResult {
  const NoiseBedRenderResult({
    required this.pcm,
    required this.rms,
    required this.offMainThread,
  });

  /// 24 kHz mono PCM16 little-endian.
  final Uint8List pcm;

  /// Post-render RMS, used to calibrate the pile-up bed gain without scanning
  /// the buffer again on the UI isolate.
  final double rms;

  /// Whether the render actually ran off the UI isolate/thread. Recorded in
  /// the latency log so a silent fallback is visible.
  final bool offMainThread;
}

/// Renders the looping SSB receiver bed outside the UI thread.
abstract interface class NoiseBedRenderer {
  Future<NoiseBedRenderResult> render(
    SsbSimConfig config,
    Duration duration,
  );
}
