/// Scalars shared by the SSB channel simulator configuration tree.
library;

/// Sentinel dB level meaning an interference source is disabled.
const double ssbLayerOffDb = -200;

/// Receiver sideband selection.
enum SsbSideband { usb, lsb }
