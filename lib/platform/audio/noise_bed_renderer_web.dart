import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/platform/audio/noise_bed_renderer_base.dart';
import 'package:web/web.dart' as web;

/// Content-hashed worker emitted by tool/web/builder/bin/build_web.dart. Falls
/// back to the stable dev name produced by
/// `dart run tool/web/builder/bin/run_web_dev.dart`, mirroring how
/// `drift_worker.js` is resolved on web.
const String _workerScriptEnv = String.fromEnvironment('NOISE_BED_WORKER_URL');
const String _devWorkerScript = 'noise_bed_worker.js';

/// Web renderer backed by one long-lived dedicated worker.
///
/// The worker is created once and reused for the process lifetime, so script
/// download, JS parse, JIT warm-up and the worker-side calibration caches
/// survive across runs (design §2.1.3). Requests carry a monotonic `requestId`
/// so a reply can never resolve a newer request. When the worker cannot be
/// started (for example a bare `flutter run -d chrome` with no compiled
/// worker), the renderer degrades to the time-budgeted main-thread path.
class _WebNoiseBedRenderer implements NoiseBedRenderer {
  new();

  final String _workerScript = _workerScriptEnv.isEmpty
      ? _devWorkerScript
      : _workerScriptEnv;

  web.Worker? _worker;
  final Map<int, Completer<NoiseBedRenderResult>> _pending =
      <int, Completer<NoiseBedRenderResult>>{};
  int _nextRequestId = 1;

  /// Set once the worker failed; the renderer never retries it and reports
  /// itself as main-thread rendered from then on.
  bool _workerFailed = false;
  bool _failureLogged = false;
  bool _started = false;

  @override
  bool get rendersOffMainThread => !_workerFailed;

  @override
  Future<NoiseBedRenderResult> render(
    SsbSimConfig config,
    Duration duration, {
    bool Function()? isAudioActive,
  }) async {
    if (!_workerFailed) {
      final result = await _tryRenderInWorker(config, duration);
      if (result != null) {
        return result;
      }
    }
    return await _renderOnMainThread(config, duration, isAudioActive);
  }

  /// Renders in the worker, or returns `null` once the worker is given up.
  Future<NoiseBedRenderResult?> _tryRenderInWorker(
    SsbSimConfig config,
    Duration duration,
  ) async {
    try {
      return await _renderInWorker(config, duration);
    } on Object catch (error, stackTrace) {
      _workerFailed = true;
      _logFallback(error, stackTrace);
      _disposeWorker();
      return null;
    }
  }

  void _logFallback(Object error, StackTrace stackTrace) {
    if (_failureLogged) {
      return;
    }
    _failureLogged = true;
    log.warn(
      'noise bed worker unavailable, falling back to chunked render',
      tag: 'audio.bed',
      error: CaughtError(error, stackTrace),
    );
  }

  Future<NoiseBedRenderResult> _renderOnMainThread(
    SsbSimConfig config,
    Duration duration,
    bool Function()? isAudioActive,
  ) async {
    final pcm = await SsbBasebandSimulator(config)
        .renderLoopPcmAsync(duration, isAudioActive: isAudioActive);
    final rms = await pcmRmsAsync(pcm, isAudioActive: isAudioActive);
    return NoiseBedRenderResult(pcm: pcm, rms: rms, offMainThread: false);
  }

  Future<NoiseBedRenderResult> _renderInWorker(
    SsbSimConfig config,
    Duration duration,
  ) {
    final worker = _ensureWorker();
    final requestId = _nextRequestId++;
    final completer = Completer<NoiseBedRenderResult>();
    _pending[requestId] = completer;

    void fail(Object error) {
      _pending.remove(requestId);
      if (!completer.isCompleted) {
        completer.completeError(error);
      }
    }

    try {
      worker.postMessage(
        jsonEncode(<String, Object?>{
          'requestId': requestId,
          'config': config.toJson(),
          'durationMs': duration.inMilliseconds,
        }).toJS,
      );
    } on Object catch (error) {
      fail(error);
      return completer.future;
    }

    return completer.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        fail(TimeoutException('noise bed worker timed out'));
        return Future<NoiseBedRenderResult>.error(
          TimeoutException('noise bed worker timed out'),
        );
      },
    );
  }

  web.Worker _ensureWorker() {
    final existing = _worker;
    if (existing != null) {
      return existing;
    }

    final worker = web.Worker(_workerScript.toJS)
      ..onmessage = _handleMessage.toJS
      ..onerror = _handleError.toJS;

    _worker = worker;
    _logWorkerStarted();
    return worker;
  }

  void _logWorkerStarted() {
    if (_started) {
      return;
    }
    _started = true;
    log.info(
      'noise bed worker started',
      tag: 'audio.bed',
      fields: <String, Object?>{'script': _workerScript},
    );
  }

  void _handleMessage(web.MessageEvent event) {
    final data = event.data! as JSObject;
    final rawId = data.getProperty<JSAny?>('requestId'.toJS);
    final requestId = (rawId as JSNumber?)?.toDartInt;
    if (requestId == null) {
      return;
    }
    final completer = _pending.remove(requestId);
    if (completer == null || completer.isCompleted) {
      // A superseded request whose reply arrived late.
      return;
    }
    _completeFromReply(completer, data);
  }

  void _completeFromReply(
    Completer<NoiseBedRenderResult> completer,
    JSObject data,
  ) {
    try {
      final rawError = data.getProperty<JSAny?>('error'.toJS);
      final error = (rawError as JSString?)?.toDart;
      if (error != null) {
        completer.completeError(StateError(error));
        return;
      }
      final buffer = data.getProperty<JSArrayBuffer>('pcm'.toJS).toDart;
      final rms = data.getProperty<JSNumber>('rms'.toJS).toDartDouble;
      completer.complete(
        NoiseBedRenderResult(
          pcm: buffer.asUint8List(),
          rms: rms,
          offMainThread: true,
        ),
      );
    } catch (error, stackTrace) {
      completer.completeError(error);
      log.error(
        'noise bed worker reply could not be read',
        tag: 'audio.bed',
        error: CaughtError(error, stackTrace),
      );
    }
  }

  void _handleError(web.Event event) {
    _workerFailed = true;
    if (!_failureLogged) {
      _failureLogged = true;
      log.warn('noise bed worker failed to start', tag: 'audio.bed');
    }
    _failAllPending(StateError('noise bed worker failed'));
    _disposeWorker();
  }

  void _failAllPending(Object error) {
    final pending = _pending.values.toList(growable: false);
    _pending.clear();
    for (final completer in pending) {
      if (!completer.isCompleted) {
        completer.completeError(error);
      }
    }
  }

  void _disposeWorker() {
    final worker = _worker;
    _worker = null;
    if (worker == null) {
      return;
    }
    worker
      ..onmessage = null
      ..onerror = null;
    try {
      worker.terminate();
    } on Object catch (_) {
      // The worker may already be gone.
    }
  }
}

NoiseBedRenderer createNoiseBedRenderer() => _WebNoiseBedRenderer();
