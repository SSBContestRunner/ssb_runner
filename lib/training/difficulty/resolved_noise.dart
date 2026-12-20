/// Effective in-signal (clip) noise settings.
class ResolvedClipNoise {
  const new({required this.enabled, required this.relativeDb});

  final bool enabled;

  /// Noise RMS relative to the normalised speech RMS, in dB.
  ///
  /// Zero is a valid level (SNR 0 dB); only [enabled] turns the source off.
  final double relativeDb;
}

/// Playback mix of the rendered environment bed.
class ResolvedEnvironmentMix {
  const new({required this.gain, required this.active});

  /// Playback gain relative to the calibrated white-noise reference RMS.
  ///
  /// Always derived from the both-sources-on reference budget, so muting one
  /// source never changes the level of QRN and QRM.
  final double gain;

  /// False when every environment source is off and no bed is needed at all.
  final bool active;
}

/// Effective background-noise parameters.
class ResolvedNoise {
  const new({
    required this.targetSnrDb,
    required this.hissEnabled,
    required this.clip,
    required this.environment,
  });

  final double targetSnrDb;

  /// Whether the calibrated white-noise floor is mixed into the bed PCM.
  final bool hissEnabled;
  final ResolvedClipNoise clip;
  final ResolvedEnvironmentMix environment;
}
