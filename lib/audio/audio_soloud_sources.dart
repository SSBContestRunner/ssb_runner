part of 'audio_soloud_engine.dart';

/// A single-slot cache of uploaded loop sources, with in-flight de-duplication.
///
/// Concurrent [obtain] calls for the identical buffer share one upload, and a
/// sequential [obtain] of the buffer that is already cached returns the hot
/// source without any I/O. Replacing the cached buffer disposes the previous
/// source unless `isActive` still reports it as playing.
class LoopSourceSlot<T extends Object> {
  new({required this._load, required this._dispose, this._isActive});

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
      return await pending;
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
    } on Object catch (_) {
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
    } on Object catch (_) {
      // A failed disposal must not break the caller.
    }
  }
}

class _SoLoudAudioSegment implements AudioSegment, AudioSegmentPosition {
  new(this._client, this._source);

  final SoLoudClient _client;
  final AudioSource _source;
  SoundHandle? _handle;

  @override
  Stream<void> get finished => _source.allInstancesFinished;

  @override
  bool get hasVoice => _source.handles.isNotEmpty;

  @override
  Duration? get playbackPosition {
    final handle = _handle;
    final client = _client;
    if (handle == null || client is! SoLoudPositionClient) return null;
    if (!client.isInitialized) return null;
    try {
      return (client as SoLoudPositionClient).getPosition(handle);
    } on Object {
      return null;
    }
  }

  @override
  void start() {
    _handle = _client.play(_source);
  }

  @override
  void pause() {
    final handle = _handle;
    if (handle == null || !_client.isInitialized) {
      return;
    }
    _client.setPause(handle, pause: true);
  }

  @override
  void resume() {
    final handle = _handle;
    if (handle == null || !_client.isInitialized) {
      return;
    }
    _client.setPause(handle, pause: false);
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
    if (_client.isInitialized) {
      try {
        _client.setVolume(handle, 0);
      } on Object catch (_) {
        // The voice may already be gone; the stop below is still safe.
      }
    }
    return _client.stop(handle);
  }

  @override
  Future<void> dispose() => _client.disposeSource(_source);
}
