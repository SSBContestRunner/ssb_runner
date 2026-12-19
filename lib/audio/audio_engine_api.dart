import 'dart:typed_data';

/// A single, already-queued audio segment.
///
/// Implementations wrap the engine's per-segment playback state. `AudioPlayer`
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

/// Optional capability of an engine segment to report its playback position.
abstract interface class AudioSegmentPosition {
  /// Current position, or null when the backend cannot report it.
  Duration? get playbackPosition;
}

/// Creates and plays short PCM segments.
///
/// The indirection keeps `AudioPlayer`'s queueing logic independent of the
/// native engine, which makes it unit-testable.
abstract interface class AudioEngine {
  bool get isInitialized;

  /// Queues [pcm] into a new single-use segment, or returns null when the
  /// segment could not be created.
  AudioSegment? createSegment(Uint8List pcm);

  /// Uploads [pcm] as a looping-ready source without playing it.
  ///
  /// The idle prewarmer calls this so the RUN tap only has to call `play`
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
  /// `AudioPlayer.isPlaying`, the watchdog and the state machine timing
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
  void setNoiseBedPaused({required bool paused});

  /// Smoothly fades the bed to [volume] over [time].
  ///
  /// Used to mute the receiver when the operator transmits and to restore the
  /// calibrated floor afterwards. A received signal does not duck the bed.
  void fadeNoiseBedVolume(double volume, Duration time);

  /// Stops and releases the noise bed.
  Future<void> stopNoiseBed();
}
