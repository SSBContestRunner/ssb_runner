/// QSB fade envelope parameters.
class ResolvedQsb {
  const new({required this.depth, required this.rate});

  final double depth;
  final double rate;
}

/// QRN (static crash) rate and level relative to the hiss reference.
class ResolvedQrn {
  const new({required this.db, required this.rate});

  final double db;
  final double rate;
}

/// Effective non-adjacent QRM layers; null means that layer is off.
class ResolvedQrm {
  const new({
    required this.beatWhistleDb,
    required this.cwDb,
    required this.rttyDb,
    required this.offsetSpeechDb,
  });

  final double? beatWhistleDb;
  final double? cwDb;
  final double? rttyDb;
  final double? offsetSpeechDb;

  bool get anyEnabled =>
      beatWhistleDb != null ||
      cwDb != null ||
      rttyDb != null ||
      offsetSpeechDb != null;
}

/// Adjacent-channel station with its optional leak and splatter children.
class ResolvedAdjacent {
  const new({
    required this.stationDb,
    required this.leakDb,
    required this.splatterDb,
  });

  final double stationDb;

  /// Attenuation of the leaked audio in dB; null when the leak child is off.
  final double? leakDb;

  /// Splatter level in dB; null when the splatter child is off.
  final double? splatterDb;
}

/// Effective environment layers; null members are off.
class ResolvedEnvironment {
  const new({
    required this.qsb,
    required this.qrn,
    required this.qrm,
    required this.adjacent,
  });

  final ResolvedQsb? qsb;
  final ResolvedQrn? qrn;
  final ResolvedQrm qrm;
  final ResolvedAdjacent? adjacent;

  bool get anyEnabled => qrn != null || qrm.anyEnabled || adjacent != null;
}
