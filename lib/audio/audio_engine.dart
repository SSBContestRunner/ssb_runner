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

  /// Source uploaded by [preloadNoiseBed] and not yet played.
  AudioSource? _preloadedSource;
  Uint8List? _preloadedPcm;
  int _preloadGeneration = 0;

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
      SoLoud.instance.disposeSource(source).catchError((_) {});
      rethrow;
    }

    return _SoLoudAudioSegment(source);
  }

  @override
  Future<bool> preloadNoiseBed(Uint8List pcm) async {
    if (!SoLoud.instance.isInitialized || pcm.isEmpty) {
      return false;
    }
    if (identical(pcm, _preloadedPcm) && _preloadedSource != null) {
      return true;
    }

    await discardPreloadedNoiseBed();
    if (!SoLoud.instance.isInitialized) {
      return false;
    }

    final generation = ++_preloadGeneration;
    AudioSource source;
    try {
      source = await _loadLoopSource(pcm);
    } catch (_) {
      return false;
    }
    if (generation != _preloadGeneration || !SoLoud.instance.isInitialized) {
      await SoLoud.instance.disposeSource(source).catchError((_) {});
      return false;
    }
    _preloadedSource = source;
    _preloadedPcm = pcm;
    return true;
  }

  @override
  Future<void> discardPreloadedNoiseBed() async {
    _preloadGeneration++;
    final source = _preloadedSource;
    _preloadedSource = null;
    _preloadedPcm = null;
    if (source != null && SoLoud.instance.isInitialized) {
      await SoLoud.instance.disposeSource(source).catchError((_) {});
    }
  }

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
      final preloaded = _takePreloadedIfMatching(pcm);
      final source = preloaded ?? await _loadLoopSource(pcm);

      if (generation != _noiseGeneration || !SoLoud.instance.isInitialized) {
        await SoLoud.instance.disposeSource(source).catchError((_) {});
        return false;
      }

      final handle = SoLoud.instance.play(
        source,
        looping: true,
        volume: volume,
      );
      if (source.handles.isEmpty) {
        await SoLoud.instance.disposeSource(source).catchError((_) {});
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

    AudioSource source;
    try {
      source = await _loadLoopSource(pcm);
    } catch (_) {
      return false;
    }
    if (generation != _noiseGeneration || !SoLoud.instance.isInitialized) {
      await SoLoud.instance.disposeSource(source).catchError((_) {});
      return false;
    }

    final handle = SoLoud.instance.play(source, looping: true, volume: 0.0);
    if (source.handles.isEmpty) {
      await SoLoud.instance.disposeSource(source).catchError((_) {});
      return false;
    }

    _noiseSource = source;
    _noiseHandle = handle;
    try {
      SoLoud.instance.fadeVolume(handle, volume, crossfade);
    } catch (_) {
      SoLoud.instance.setVolume(handle, volume);
    }

    if (previousHandle != null && previousSource != null) {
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
    SoLoud.instance.stop(handle).catchError((_) {});
    if (source != null) {
      SoLoud.instance.disposeSource(source).catchError((_) {});
    }
  }

  AudioSource? _takePreloadedIfMatching(Uint8List pcm) {
    if (!identical(pcm, _preloadedPcm)) {
      return null;
    }
    final source = _preloadedSource;
    _preloadedSource = null;
    _preloadedPcm = null;
    _preloadGeneration++;
    return source;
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
    if (source != null && SoLoud.instance.isInitialized) {
      await SoLoud.instance.disposeSource(source).catchError((_) {});
    }
    if (retiringSource != null && SoLoud.instance.isInitialized) {
      await SoLoud.instance.disposeSource(retiringSource).catchError((_) {});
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
