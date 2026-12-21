part of 'audio_loader.dart';

typedef _WarmUpBatch = ({
  AudioWarmUpRequest request,
  List<String> accents,
  Set<String> canonical,
  int generation,
});

/// Lifecycle-tracked background warm-up execution with cooperative cancellation.
extension _AudioLoaderWarmUp on AudioLoader {
  Future<void> _runWarmUp(AudioWarmUpRequest request, int generation) async {
    final stopwatch = Stopwatch()..start();
    final accents = request.accentDirs.toList();
    AudioLoader._activeWarmUps++;
    // Set the chip before the manifest await so callers observing warmingUp
    // never mistake an in-flight warm-up for an idle one.
    _setWarmingUp(generation, request.progress, value: true);
    try {
      // The (Voice Pack or AssetManifest) index filters paths that do not
      // exist, replacing the old per-accent burst of 17 guaranteed 404s.
      final available = await availableVoiceAssetPaths();
      if (_isWarmUpStale(generation)) {
        return;
      }
      final canonical = _warmUpCanonical(
        accents,
        request.phonicType,
        available,
      );
      if (canonical.isEmpty) {
        return;
      }
      await _warmUpAndLog((
        request: request,
        accents: accents,
        canonical: canonical,
        generation: generation,
      ), stopwatch);
    } finally {
      AudioLoader._activeWarmUps--;
      // Clear the chip only after the finished log so observing false means
      // the warm-up (and its observable side effects) has fully settled.
      _setWarmingUp(generation, request.progress, value: false);
    }
  }

  Future<void> _warmUpAndLog(_WarmUpBatch batch, Stopwatch stopwatch) async {
    final request = batch.request;
    final busyAtStart = request.progress.isPlaying?.call() ?? false;
    final concurrency = _warmUpConcurrency(
      request.concurrency,
      busy: busyAtStart,
    );
    final paced = await _loadWarmUpClips(
      batch.canonical,
      concurrency,
      request.progress.isPlaying,
      batch.generation,
    );
    if (_isWarmUpStale(batch.generation)) {
      return;
    }
    log.info(
      'audio warm-up finished',
      tag: 'audio',
      fields: <String, Object?>{
        'accents': batch.accents.join(','),
        'clips': batch.canonical.length,
        'durMs': stopwatch.elapsedMilliseconds,
        'stage': request.progress.stage,
        'concurrency': concurrency,
        'throttled': busyAtStart || paced,
      },
    );
  }

  /// Effective upload concurrency: serial while a voice is audible.
  int _warmUpConcurrency(int? requested, {required bool busy}) {
    if (busy) {
      return 1;
    }
    return requested ?? (PlatformCapabilities.isWeb ? 8 : 4);
  }

  /// Shows or clears the "loading voice pack" chip for [generation].
  void _setWarmingUp(
    int generation,
    AudioWarmUpProgress progress, {
    required bool value,
  }) {
    if (progress.reportProgress && _warmUpGeneration == generation) {
      warmingUp.value = value;
    }
  }

  /// Loads every clip in [canonical]; returns true when pacing kicked in.
  Future<bool> _loadWarmUpClips(
    Set<String> canonical,
    int concurrency,
    bool Function()? isPlaying,
    int generation,
  ) async {
    var paced = false;
    await _forEachConcurrent(
      canonical.toList(),
      concurrency,
      isCancelled: () => _isWarmUpStale(generation),
      action: (path) async {
        await _loadWarmUpClip(path, generation);
        if (_isWarmUpStale(generation)) {
          return;
        }
        if (isPlaying?.call() ?? false) {
          // Never compete with an audible segment for the audio callback.
          paced = true;
          await Future<void>.delayed(const Duration(milliseconds: 14));
        }
      },
    );
    return paced;
  }

  Future<void> _loadWarmUpClip(String path, int generation) async {
    try {
      await loadAssetsPcmData(path);
    } on Object catch (error, stackTrace) {
      if (_isWarmUpStale(generation)) {
        return;
      }
      log.error(
        'audio warm-up clip failed',
        tag: 'audio',
        fields: <String, Object?>{'path': path},
        error: CaughtError(error, stackTrace),
      );
    }
  }

  static Future<void> _forEachConcurrent(
    List<String> paths,
    int concurrency, {
    required bool Function() isCancelled,
    required Future<void> Function(String path) action,
  }) async {
    var next = 0;
    Future<void> worker() async {
      while (!isCancelled()) {
        final index = next++;
        if (index >= paths.length) {
          return;
        }
        await action(paths[index]);
      }
    }

    final workers = min(concurrency, paths.length);
    await Future.wait(List.generate(workers, (_) => worker()));
  }
}
