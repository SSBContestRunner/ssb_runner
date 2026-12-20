/// Per-station carrier offset and strength variation (signal path).
class ResolvedStation {
  const new({
    required this.carrierOffsetMaxHz,
    required this.gainMinDb,
    required this.gainMaxDb,
  });

  /// Maximum absolute carrier offset in Hz; 0 disables the offset.
  final double carrierOffsetMaxHz;

  /// Strength-variation range in dB; (0, 0) disables it.
  final double gainMinDb;
  final double gainMaxDb;

  bool get hasCarrierOffset => carrierOffsetMaxHz > 0;
  bool get hasGainVariation => gainMinDb != 0 || gainMaxDb != 0;
}

/// Effective incoming-voice parameters after resolving the controls.
class ResolvedVoice {
  const new({
    required this.playbackRate,
    required this.processorDrive,
    required this.stageHints,
    required this.station,
  });

  final double playbackRate;
  final double processorDrive;
  final bool stageHints;
  final ResolvedStation station;
}
