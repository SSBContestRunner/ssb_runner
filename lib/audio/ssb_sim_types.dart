/// Scalars shared by the SSB channel simulator configuration tree.
library;

/// Sentinel dB level meaning an interference source is disabled.
const double ssbLayerOffDb = -200;

/// Receiver sideband selection.
enum SsbSideband { usb, lsb }

/// Legacy shared random stream: white noise and splatter share one RNG and the
/// single-station offset and strength spread share one RNG.
const int ssbLegacyRandomStreamVersion = 1;

/// Current per-source random streams: every source derives its own sub-stream
/// so toggling one source never reshuffles the others.
const int ssbCurrentRandomStreamVersion = 2;
