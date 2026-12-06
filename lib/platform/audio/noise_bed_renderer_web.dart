import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/audio/noise_bed_renderer_base.dart';
import 'package:web/web.dart' as web;

/// Content-hashed worker emitted by tool/web/build_web.dart. Empty during
/// `flutter run -d chrome`, where the chunked fallback below is used.
const String _workerScript =
    String.fromEnvironment('NOISE_BED_WORKER_URL');

/// Web renderer: a dedicated worker keeps the 30 s synthesis off the UI
/// thread. When no worker is available the render is chunked with event-loop
/// yields so the RUN tap still paints.
class WebNoiseBedRenderer implements NoiseBedRenderer {
  const WebNoiseBedRenderer();

  @override
  Future<NoiseBedRenderResult> render(
    SsbSimConfig config,
    Duration duration,
  ) async {
    if (_workerScript.isNotEmpty) {
      try {
        return await _renderInWorker(config, duration);
      } catch (error, stackTrace) {
        log.warn(
          'noise bed worker unavailable, falling back to chunked render',
          tag: 'audio.bed',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }

    final pcm = await SsbBasebandSimulator(
      config,
    ).renderLoopPcmAsync(duration);
    return NoiseBedRenderResult(
      pcm: pcm,
      rms: pcmRms(pcm),
      offMainThread: false,
    );
  }

  Future<NoiseBedRenderResult> _renderInWorker(
    SsbSimConfig config,
    Duration duration,
  ) {
    final completer = Completer<NoiseBedRenderResult>();
    final worker = web.Worker(_workerScript.toJS);
    var settled = false;

    void finish(NoiseBedRenderResult? result, Object? error) {
      if (settled) return;
      settled = true;
      try {
        worker.terminate();
      } catch (_) {
        // The worker may already be gone.
      }
      if (error != null) {
        completer.completeError(error);
      } else {
        completer.complete(result!);
      }
    }

    worker.onmessage = ((web.MessageEvent event) {
      try {
        final data = event.data as JSObject;
        final buffer = data.getProperty<JSArrayBuffer>('pcm'.toJS).toDart;
        final rms = data.getProperty<JSNumber>('rms'.toJS).toDartDouble;
        finish(
          NoiseBedRenderResult(
            pcm: buffer.asUint8List(),
            rms: rms,
            offMainThread: true,
          ),
          null,
        );
      } catch (error, stackTrace) {
        finish(null, error);
        log.error(
          'noise bed worker reply could not be read',
          tag: 'audio.bed',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }).toJS;

    worker.onerror = ((web.Event event) {
      finish(null, StateError('noise bed worker failed'));
    }).toJS;

    worker.postMessage(
      jsonEncode(<String, Object?>{
        'config': config.toJson(),
        'durationMs': duration.inMilliseconds,
      }).toJS,
    );

    return completer.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        finish(null, TimeoutException('noise bed worker timed out'));
        throw TimeoutException('noise bed worker timed out');
      },
    );
  }
}

NoiseBedRenderer createNoiseBedRenderer() => const WebNoiseBedRenderer();
