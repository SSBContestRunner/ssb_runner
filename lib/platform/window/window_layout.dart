import 'dart:math';
import 'dart:ui' show Size;

/// Content size + platform non-client area = window frame size.
///
/// The chrome is measured at runtime (`window.size - window.contentSize`) so no
/// platform title-bar height is hard-coded.
Size minimumFrameFor(Size content, Size chrome) =>
    Size(content.width + chrome.width, content.height + chrome.height);

/// Raises a saved size to the minimum content area and caps it at the primary
/// display's work area.
Size clampWindowContentSize(Size saved, Size minimum, Size? workArea) {
  var width = max(saved.width, minimum.width);
  var height = max(saved.height, minimum.height);
  if (workArea != null) {
    width = min(width, workArea.width);
    height = min(height, workArea.height);
  }
  return Size(width, height);
}
