import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:ssb_runner/audio/pcm_to_wav.dart';

/// A single, already-queued audio segment.
///
/// Implementations wrap the engine's per-segment playback state. [AudioPlayer]
/// subscribes to [finished] before calling [start], so a completion event can
/// never be missed.
abstract interface class AudioSegment {
  /// Emits once when the segment has finished playing (or was stopped).
  Stream<void> get finished;

  /// Whether a voice was actually allocated by [start].
  bool get hasVoice;

  /// Starts playback. Called exactly once.
  void start();

  /// Pauses the voice in place, if one is playing.
  ///
  /// Used by the training pause: the segment keeps its playback position so
  /// resuming continues from the exact pause point instead of restarting.
  void pause();

  /// Resumes a voice paused by [pause].
  void resume();

  /// Stops the voice, if one is playing.
  Future<void> stop();

  /// Releases the underlying resources.
  Future<void> dispose();
}

/// Creates and plays short PCM segments.
///
/// The indirection keeps [AudioPlayer]'s queueing logic independent of the
/// native engine, which makes it unit-testable.
abstract interface class AudioEngine {
  bool get isInitialized;

  /// Queues [pcm] into a new single-use segment, or returns null when the
  /// segment could not be created.
  AudioSegment? createSegment(Uint8List pcm);

  /// Uploads [pcm] as a looping-ready source without playing it.
  ///
  /// The idle prewarmer calls this so the RUN tap only has to call [play]
  /// (design "web_first_launch_audio_sync_design.md" §2.1.2). A later
  /// [startNoiseBed] with the identical buffer reuses the uploaded source.
  Future<bool> preloadNoiseBed(Uint8List pcm);

  /// Releases a source uploaded by [preloadNoiseBed] and never played.
  Future<void> discardPreloadedNoiseBed();

  /// Starts a constant, looping receiver noise bed.
  ///
  /// [pcm] is raw 24 kHz mono 16-bit little-endian PCM; the engine wraps it in
  /// a WAV container so it can be loaded as a normal, reliably loopable source.
  /// Returns true when a looping voice was started, and false when the engine
  /// was not ready, in which case the caller may retry.
  ///
  /// The bed lives outside the segment queue on purpose: if it were queued,
  /// silent gaps would look like "incoming audio playing" and would distort
  /// [AudioPlayer.isPlaying], the watchdog and the state machine timing
  /// (design §5.1).
  Future<bool> startNoiseBed(Uint8List pcm, {double volume = 0.0});

  /// Crossfades from the running bed to a new full-length [pcm].
  ///
  /// Used by the progressive two-stage bed: the fast 2.5 s intro fades out
  /// while the 30 s bed fades in, without a silent gap (design §2.2).
  Future<bool> upgradeNoiseBed(
    Uint8List pcm, {
    required double volume,
    Duration crossfade = const Duration(milliseconds: 150),
  });

  /// Adjusts the bed gain immediately. A no-op when no bed is active.
  void setNoiseBedVolume(double volume);

  /// Pauses or resumes the looping bed. A no-op when no bed is active.
  void setNoiseBedPaused(bool paused);

  /// Smoothly fades the bed to [volume] over [time].
  ///
  /// Used to mute the receiver when the operator transmits and to restore the
  /// calibrated floor afterwards. A received signal does not duck the bed.
  void fadeNoiseBedVolume(double volume, Duration time);

  /// Stops and releases the noise bed.
  Future<void> stopNoiseBed();
}

/// [AudioEngine] backed by flutter_soloud.
///
/// Each segment is a `BufferingType.released` buffer stream that is marked
/// complete with [SoLoud.setDataIsEnded] and played exactly once. Completion is
/// reported by [AudioSource.allInstancesFinished].
class SoLoudAudioEngine implements AudioEngine {
  SoLoudAudioEngine();

  AudioSource? _noiseSource;
  SoundHandle? _noiseHandle;

  /// Single hot slot for the receiver bed source.
  ///
  /// Preloads and starts share it, so an upload already in flight is awaited
  /// instead of repeated, and a later start with the identical buffer reuses
  /// the decoded source instead of paying `loadMem` again.
  late final LoopSourceSlot<AudioSource> _bedSources =
      LoopSourceSlot<AudioSource>(
        load: _loadLoopSource,
        dispose: (source) => SoLoud.instance.disposeSource(source),
        isActive: (source) =>
            identical(source, _noiseSource) ||
            identical(source, _retiringSource),
      );

  /// Bed being faded out after a progressive upgrade.
  AudioSource? _retiringSource;
  SoundHandle? _retiringHandle;

  /// Bumped whenever the bed is (re)started or stopped, so a slow [loadMem]
  /// that loses the race is disposed instead of playing behind a newer bed.
  int _noiseGeneration = 0;

  @override
  bool get isInitialized => SoLoud.instance.isInitialized;

  @override
  AudioSegment? createSegment(Uint8List pcm) {
    final source = SoLoud.instance.setBufferStream(
      bufferingType: BufferingType.released,
      channels: Channels.mono,
      bufferingTimeNeeds: 0.1,
    );

    try {
      SoLoud.instance.addAudioDataStream(source, pcm);
      SoLoud.instance.setDataIsEnded(source);
    } catch (_) {
      unawaited(SoLoud.instance.disposeSource(source).catchError((_) {}));
      rethrow;
    }

    return _SoLoudAudioSegment(source);
  }

  @override
  Future<bool> preloadNoiseBed(Uint8List pcm) async {
    if (!SoLoud.instance.isInitialized || pcm.isEmpty) {
      return false;
    }
    return await _bedSources.obtain(pcm) != null;
  }

  @override
  Future<void> discardPreloadedNoiseBed() => _bedSources.discard();

  @override
  Future<bool> startNoiseBed(Uint8List pcm, {double volume = 0.0}) async {
    await stopNoiseBed();
    if (!SoLoud.instance.isInitialized || pcm.isEmpty) {
      return false;
    }

    // A decoded in-memory WAV loops sample-accurately for as long as the
    // session runs. A `BufferingType.released` stream must not be used here:
    // it frees data as it plays, so the bed would go silent after one pass.
    final generation = ++_noiseGeneration;
    try {
      // Reuses the hot source, or awaits an upload that is already in flight
      // for this exact buffer, so a preload and a start never both pay for
      // `loadMem` (the old double-upload cost ~213 ms on web).
      final source = await _bedSources.obtain(pcm);
      if (source == null) {
        return false;
      }

      if (generation != _noiseGeneration || !SoLoud.instance.isInitialized) {
        // The source stays cached; a newer start can still reuse it.
        return false;
      }

      final handle = SoLoud.instance.play(
        source,
        looping: true,
        volume: volume,
      );
      if (source.handles.isEmpty) {
        // Keep the source cached: only the voice allocation failed.
        return false;
      }

      _noiseSource = source;
      _noiseHandle = handle;
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> upgradeNoiseBed(
    Uint8List pcm, {
    required double volume,
    Duration crossfade = const Duration(milliseconds: 150),
  }) async {
    if (!SoLoud.instance.isInitialized || pcm.isEmpty) {
      return false;
    }
    final generation = _noiseGeneration;
    final previousHandle = _noiseHandle;
    final previousSource = _noiseSource;

    final source = await _bedSources.obtain(pcm);
    if (source == null) {
      return false;
    }
    if (generation != _noiseGeneration || !SoLoud.instance.isInitialized) {
      // The source stays cached; a newer start can still reuse it.
      return false;
    }

    final handle = SoLoud.instance.play(source, looping: true, volume: 0.0);
    if (source.handles.isEmpty) {
      // Keep the source cached: only the voice allocation failed.
      return false;
    }

    _noiseSource = source;
    _noiseHandle = handle;
    try {
      SoLoud.instance.fadeVolume(handle, volume, crossfade);
    } catch (_) {
      SoLoud.instance.setVolume(handle, volume);
    }

    if (previousHandle != null &&
        previousSource != null &&
        !identical(previousSource, source)) {
      _retireBed(previousHandle, previousSource, generation, crossfade);
    }
    return true;
  }

  void _retireBed(
    SoundHandle handle,
    AudioSource source,
    int generation,
    Duration crossfade,
  ) {
    try {
      SoLoud.instance.fadeVolume(handle, 0, crossfade);
    } catch (_) {
      // The fade is best-effort; the stop below is still safe.
    }
    final retiredHandle = _retiringHandle;
    final retiredSource = _retiringSource;
    _retiringHandle = handle;
    _retiringSource = source;
    if (retiredHandle != null) {
      _stopRetired(retiredHandle, retiredSource);
    }
    Timer(crossfade + const Duration(milliseconds: 40), () {
      if (generation != _noiseGeneration) {
        return;
      }
      _stopRetired(handle, source);
      if (identical(_retiringHandle, handle)) {
        _retiringHandle = null;
        _retiringSource = null;
      }
    });
  }

  void _stopRetired(SoundHandle handle, AudioSource? source) {
    if (!SoLoud.instance.isInitialized) {
      return;
    }
    unawaited(SoLoud.instance.stop(handle).catchError((_) {}));
    if (source != null) {
      unawaited(SoLoud.instance.disposeSource(source).catchError((_) {}));
    }
  }

  Future<AudioSource> _loadLoopSource(Uint8List pcm) =>
      SoLoud.instance.loadMem('noise_bed.wav', pcm16ToWav(pcm));

  @override
  void setNoiseBedVolume(double volume) {
    final handle = _noiseHandle;
    if (handle == null || !SoLoud.instance.isInitialized) {
      return;
    }
    SoLoud.instance.setVolume(handle, volume);
  }

  @override
  void setNoiseBedPaused(bool paused) {
    final handle = _noiseHandle;
    if (handle == null || !SoLoud.instance.isInitialized) {
      return;
    }
    SoLoud.instance.setPause(handle, paused);
  }

  @override
  void fadeNoiseBedVolume(double volume, Duration time) {
    final handle = _noiseHandle;
    if (handle == null || !SoLoud.instance.isInitialized) {
      return;
    }
    try {
      SoLoud.instance.fadeVolume(handle, volume, time);
    } catch (_) {
      // A fade on a just-stopped voice is harmless; the next mute/restore
      // recomputes the target anyway.
    }
  }

  @override
  Future<void> stopNoiseBed() async {
    _noiseGeneration++;
    final handle = _noiseHandle;
    final source = _noiseSource;
    final retiringHandle = _retiringHandle;
    final retiringSource = _retiringSource;
    _noiseHandle = null;
    _noiseSource = null;
    _retiringHandle = null;
    _retiringSource = null;

    if (handle != null && SoLoud.instance.isInitialized) {
      await SoLoud.instance.stop(handle).catchError((_) {});
    }
    if (retiringHandle != null && SoLoud.instance.isInitialized) {
      await SoLoud.instance.stop(retiringHandle).catchError((_) {});
    }
    // Keep the cached source hot: stopping a run must not force the next replay
    // or run to re-upload ~1.4 MB. It is disposed only when the cache is
    // replaced or explicitly discarded.
    if (source != null &&
        !identical(source, _bedSources.cached) &&
        SoLoud.instance.isInitialized) {
      await SoLoud.instance.disposeSource(source).catchError((_) {});
    }
    if (retiringSource != null &&
        !identical(retiringSource, _bedSources.cached) &&
        SoLoud.instance.isInitialized) {
      await SoLoud.instance.disposeSource(retiringSource).catchError((_) {});
    }
  }
}

/// A single-slot cache of uploaded loop sources, with in-flight de-duplication.
///
/// Concurrent [obtain] calls for the identical buffer share one upload, and a
/// sequential [obtain] of the buffer that is already cached returns the hot
/// source without any I/O. Replacing the cached buffer disposes the previous
/// source unless [isActive] still reports it as playing.
class LoopSourceSlot<T extends Object> {
  LoopSourceSlot({required this._load, required this._dispose, this._isActive});

  final Future<T> Function(Uint8List pcm) _load;
  final Future<void> Function(T source) _dispose;
  final bool Function(T source)? _isActive;

  T? _cached;
  Uint8List? _cachedPcm;
  Uint8List? _pendingPcm;
  Future<T?>? _pending;
  int _generation = 0;

  T? get cached => _cached;

  /// Returns the source for [pcm], uploading it only when necessary.
  Future<T?> obtain(Uint8List pcm) async {
    final cached = _cached;
    if (cached != null && identical(pcm, _cachedPcm)) {
      return cached;
    }
    final pending = _pending;
    if (pending != null && identical(pcm, _pendingPcm)) {
      return pending;
    }

    final generation = ++_generation;
    final future = _upload(pcm, generation);
    _pendingPcm = pcm;
    _pending = future;
    try {
      return await future;
    } finally {
      if (identical(_pending, future)) {
        _pending = null;
        _pendingPcm = null;
      }
    }
  }

  /// Drops the slot unless its source is still playing.
  Future<void> discard() async {
    _generation++;
    final cached = _cached;
    _cached = null;
    _cachedPcm = null;
    if (cached == null) {
      return;
    }
    if (_isActive?.call(cached) ?? false) {
      return;
    }
    await _disposeSource(cached);
  }

  Future<T?> _upload(Uint8List pcm, int generation) async {
    T source;
    try {
      source = await _load(pcm);
    } catch (_) {
      return null;
    }
    if (generation != _generation) {
      await _disposeSource(source);
      return null;
    }

    final previous = _cached;
    _cached = source;
    _cachedPcm = pcm;
    if (previous != null &&
        !identical(previous, source) &&
        !(_isActive?.call(previous) ?? false)) {
      await _disposeSource(previous);
    }
    return source;
  }

  Future<void> _disposeSource(T source) async {
    try {
      await _dispose(source);
    } catch (_) {
      // A failed disposal must not break the caller.
    }
  }
}

class _SoLoudAudioSegment implements AudioSegment {
  _SoLoudAudioSegment(this._source);

  final AudioSource _source;
  SoundHandle? _handle;

  @override
  Stream<void> get finished => _source.allInstancesFinished;

  @override
  bool get hasVoice => _source.handles.isNotEmpty;

  @override
  void start() {
    _handle = SoLoud.instance.play(_source);
  }

  @override
  void pause() {
    final handle = _handle;
    if (handle == null || !SoLoud.instance.isInitialized) {
      return;
    }
    SoLoud.instance.setPause(handle, true);
  }

  @override
  void resume() {
    final handle = _handle;
    if (handle == null || !SoLoud.instance.isInitialized) {
      return;
    }
    SoLoud.instance.setPause(handle, false);
  }

  @override
  Future<void> stop() {
    final handle = _handle;
    if (handle == null) {
      return Future<void>.value();
    }
    // Web `stop()` on a released buffer stream can block for ~300 ms. Muting
    // first makes an interrupted send (F5 / Esc / Stop) silent immediately,
    // while the actual stop/dispose continues asynchronously in the caller.
    if (SoLoud.instance.isInitialized) {
      try {
        SoLoud.instance.setVolume(handle, 0);
      } catch (_) {
        // The voice may already be gone; the stop below is still safe.
      }
    }
    return SoLoud.instance.stop(handle);
  }

  @override
  Future<void> dispose() => SoLoud.instance.disposeSource(_source);
}
