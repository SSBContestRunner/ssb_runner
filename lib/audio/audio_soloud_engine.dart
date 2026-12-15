import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:ssb_runner/audio/audio_engine_api.dart';
import 'package:ssb_runner/audio/audio_soloud_client.dart';
import 'package:ssb_runner/audio/pcm_to_wav.dart';

part 'audio_soloud_sources.dart';

/// [AudioEngine] backed by flutter_soloud.
///
/// Each segment is a `BufferingType.released` buffer stream that is marked
/// complete with [SoLoud.setDataIsEnded] and played exactly once. Completion is
/// reported by [AudioSource.allInstancesFinished].
class SoLoudAudioEngine implements AudioEngine {
  new({SoLoudClient? client}) : _client = client ?? const SoLoudClient.native();

  final SoLoudClient _client;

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
        dispose: _client.disposeSource,
        isActive: (source) =>
            identical(source, _noiseSource) ||
            identical(source, _retiringSource),
      );

  /// Bed being faded out after a progressive upgrade.
  AudioSource? _retiringSource;
  SoundHandle? _retiringHandle;

  /// Bumped whenever the bed is (re)started or stopped, so a slow `loadMem`
  /// that loses the race is disposed instead of playing behind a newer bed.
  int _noiseGeneration = 0;

  @override
  bool get isInitialized => _client.isInitialized;

  @override
  AudioSegment? createSegment(Uint8List pcm) {
    final source = _client.setBufferStream(
      bufferingType: BufferingType.released,
      bufferingTimeNeeds: 0.1,
    );

    try {
      _client
        ..addAudioDataStream(source, pcm)
        ..setDataIsEnded(source);
    } catch (_) {
      unawaited(_client.disposeSource(source).catchError((_) {}));
      rethrow;
    }

    return _SoLoudAudioSegment(_client, source);
  }

  @override
  Future<bool> preloadNoiseBed(Uint8List pcm) async {
    if (!_client.isInitialized || pcm.isEmpty) {
      return false;
    }
    return await _bedSources.obtain(pcm) != null;
  }

  @override
  Future<void> discardPreloadedNoiseBed() => _bedSources.discard();

  @override
  Future<bool> startNoiseBed(Uint8List pcm, {double volume = 0.0}) async {
    await stopNoiseBed();
    if (!_client.isInitialized || pcm.isEmpty) {
      return false;
    }
    return await _startBed(pcm, volume);
  }

  Future<bool> _startBed(Uint8List pcm, double volume) async {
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
      if (!_isCurrentBed(generation)) {
        // The source stays cached; a newer start can still reuse it.
        return false;
      }

      final handle = _client.play(source, looping: true, volume: volume);
      if (source.handles.isEmpty) {
        // Keep the source cached: only the voice allocation failed.
        return false;
      }

      _noiseSource = source;
      _noiseHandle = handle;
      return true;
    } on Object catch (_) {
      return false;
    }
  }

  @override
  Future<bool> upgradeNoiseBed(
    Uint8List pcm, {
    required double volume,
    Duration crossfade = const Duration(milliseconds: 150),
  }) async {
    if (!_client.isInitialized || pcm.isEmpty) {
      return false;
    }
    final generation = _noiseGeneration;
    final previousHandle = _noiseHandle;
    final previousSource = _noiseSource;

    final source = await _bedSources.obtain(pcm);
    if (source == null) {
      return false;
    }
    if (!_isCurrentBed(generation)) {
      // The source stays cached; a newer start can still reuse it.
      return false;
    }

    final handle = _client.play(source, looping: true, volume: 0);
    if (source.handles.isEmpty) {
      // Keep the source cached: only the voice allocation failed.
      return false;
    }

    _noiseSource = source;
    _noiseHandle = handle;
    _fadeToTarget(handle, volume, crossfade);

    if (previousHandle != null &&
        previousSource != null &&
        !identical(previousSource, source)) {
      _retireBed(previousHandle, previousSource, generation, crossfade);
    }
    return true;
  }

  void _fadeToTarget(SoundHandle handle, double volume, Duration crossfade) {
    try {
      _client.fadeVolume(handle, volume, crossfade);
    } on Object catch (_) {
      _client.setVolume(handle, volume);
    }
  }

  void _retireBed(
    SoundHandle handle,
    AudioSource source,
    int generation,
    Duration crossfade,
  ) {
    try {
      _client.fadeVolume(handle, 0, crossfade);
    } on Object catch (_) {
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
    if (!_client.isInitialized) {
      return;
    }
    unawaited(_client.stop(handle).catchError((_) {}));
    if (source != null) {
      unawaited(_client.disposeSource(source).catchError((_) {}));
    }
  }

  Future<AudioSource> _loadLoopSource(Uint8List pcm) =>
      _client.loadMem('noise_bed.wav', pcm16ToWav(pcm));

  @override
  void setNoiseBedVolume(double volume) {
    final handle = _noiseHandle;
    if (handle == null || !_client.isInitialized) {
      return;
    }
    _client.setVolume(handle, volume);
  }

  @override
  void setNoiseBedPaused({required bool paused}) {
    final handle = _noiseHandle;
    if (handle == null || !_client.isInitialized) {
      return;
    }
    _client.setPause(handle, pause: paused);
  }

  @override
  void fadeNoiseBedVolume(double volume, Duration time) {
    final handle = _noiseHandle;
    if (handle == null || !_client.isInitialized) {
      return;
    }
    try {
      _client.fadeVolume(handle, volume, time);
    } on Object catch (_) {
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

    await _stopVoice(handle);
    await _stopVoice(retiringHandle);
    // Keep the cached source hot: stopping a run must not force the next replay
    // or run to re-upload ~1.4 MB. It is disposed only when the cache is
    // replaced or explicitly discarded.
    await _releaseIfUncached(source);
    await _releaseIfUncached(retiringSource);
  }

  Future<void> _stopVoice(SoundHandle? handle) async {
    if (handle == null || !_client.isInitialized) {
      return;
    }
    await _client.stop(handle).catchError((_) {});
  }

  Future<void> _releaseIfUncached(AudioSource? source) async {
    if (source == null ||
        identical(source, _bedSources.cached) ||
        !_client.isInitialized) {
      return;
    }
    await _client.disposeSource(source).catchError((_) {});
  }

  bool _isCurrentBed(int generation) =>
      generation == _noiseGeneration && _client.isInitialized;
}
