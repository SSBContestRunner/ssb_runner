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
  /// Whether [render] can currently run off the UI thread.
  ///
  /// False on the main-thread chunked fallback (no worker script, worker
  /// failed to start, or web before the worker was configured). The player uses
  /// it to decide between the bounded sync gate and the progressive two-stage
  /// bed (design §2.2).
  bool get rendersOffMainThread;

  Future<NoiseBedRenderResult> render(
    SsbSimConfig config,
    Duration duration, {
    bool Function()? isAudioActive,
  });
}

/// Length of the progressive fast-intro bed rendered when the full 30 s bed
/// cannot arrive inside the first-question sync gate (design §2.2).
const Duration fastBedDuration = Duration(milliseconds: 2500);
