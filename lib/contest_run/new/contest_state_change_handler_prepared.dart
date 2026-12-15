part of 'contest_state_change_handler.dart';

/// Pre-synthesises the audio the next question will immediately play.
///
/// The work happens while the sign-off is still audible: the task is registered
/// synchronously, so the transition either consumes the prepared bytes or waits
/// for them and never processes the same question twice.
mixin _Prefetcher on ContestHandlerBase {
  @override
  Future<void> _prefetchAnswerAudio(
    ContestAnswer answer, {
    required Map<String, String> pileupAccents,
  }) async {
    final roundGeneration = _roundGeneration;
    _cancelPreparedAudio();
    final key = _preparedKeyForAnswer(answer, pileupAccents);
    final task = _PreparedAudioTask(key);
    _preparedAudioTask = task;

    try {
      final prepared = await _prepareAnswer(answer, key, pileupAccents, (
        roundGeneration: roundGeneration,
        task: task,
      ));
      task.complete(prepared: prepared);
    } on Object catch (error, stackTrace) {
      task.complete(prepared: false);
      log.debug(
        'next answer prefetch failed',
        tag: 'audio.latency',
        fields: <String, Object?>{'call': answer.callSign},
        error: CaughtError(error, stackTrace),
      );
    }
  }

  /// Renders the next question into the player's prepared slot.
  Future<bool> _prepareAnswer(
    ContestAnswer answer,
    String key,
    Map<String, String> pileupAccents,
    ({int roundGeneration, _PreparedAudioTask task}) guard,
  ) async {
    final rendered = await _remoteVoice.renderForAnswer(
      answer,
      pileupAccents: pileupAccents,
      roundGeneration: guard.roundGeneration,
    );
    if (_disposed ||
        _roundGeneration != guard.roundGeneration ||
        guard.task.isCompleted) {
      return false;
    }
    if (rendered == null) {
      return false;
    }
    return _audioPlayer.prepareNextAudio(
      rendered.pcm,
      key: key,
      clip: rendered.clip,
    );
  }

  /// Key identifying what the next initial playback will contain.
  ///
  /// Returns null for playback types that are not the question audio, so only
  /// the prepared next question can ever be consumed.
  @override
  String? _preparedKeyForPlayType(
    AudioPlayType playType,
    Map<String, String> pileupAccents,
    String? accentDirOverride,
  ) => switch (playType) {
    PlayCall() => _callKey(playType, accentDirOverride),
    PlayPileup() => _pileupKey(
      playType.calls,
      _remoteVoice.pileupAccentDirs(playType.calls, pileupAccents),
    ),
    PlaySearchAndPounce() =>
      '$_roundGeneration|sp|${playType.call}|'
          '${_remoteVoice.accentFor(playType.call)}',
    _ => null,
  };

  /// Key of a station's call clip.
  ///
  /// Only a station's own callsign reaches this path: the receiver never plays
  /// our call as a remote voice, so the key always carries the remote accent.
  String _callKey(PlayCall playType, String? accentDirOverride) {
    final accent =
        accentDirOverride ?? _remoteVoice.accentFor(playType.callToPlay);
    return '$_roundGeneration|call|false|${playType.callToPlay}|$accent';
  }

  String _preparedKeyForAnswer(
    ContestAnswer answer,
    Map<String, String> pileupAccents,
  ) {
    if (answer.isSearchAndPounce) {
      return '$_roundGeneration|sp|${answer.callSign}|'
          '${_remoteVoice.accentFor(answer.callSign)}';
    }
    if (answer.pileupCallsigns.length > 1) {
      return _pileupKey(
        answer.pileupCallsigns,
        _remoteVoice.pileupAccentDirs(answer.pileupCallsigns, pileupAccents),
      );
    }
    return '$_roundGeneration|call|false|${answer.callSign}|'
        '${_remoteVoice.accentFor(answer.callSign)}';
  }

  String _pileupKey(List<String> calls, List<String> accentDirs) =>
      '$_roundGeneration|pileup|'
      '${[for (var index = 0; index < calls.length; index++) '${calls[index]}@${accentDirs[index]}'].join(',')}';
}
