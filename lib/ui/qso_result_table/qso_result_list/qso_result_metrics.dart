/// Column metrics shared by the log header and every row so the labels stay
/// aligned with the data.
///
/// A full HH:MM:SS timestamp at 13px needs 54px of Iosevka advance plus the
/// 2 × [qsoCellPadding] cell padding; 84 leaves enough slack that it does not
/// ellipsise.
const double qsoUtcColumnWidth = 84;
const double qsoCallColumnFlex = 105;
const double qsoRstColumnWidth = 52;
const double qsoExchangeColumnFlex = 100;
const double qsoCorrectionsColumnWidth = 132;
const double qsoReplayColumnWidth = 48;
const double qsoMarkColumnWidth = 44;
const double qsoCellPadding = 10;

/// Below this width the replay action is dropped so the data columns keep
/// their guaranteed widths instead of overflowing.
const double qsoReplayColumnMinWidth = 420;
const double qsoMarkColumnMinWidth = 360;
