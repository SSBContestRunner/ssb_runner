#ifndef RUNNER_SHARE_CLIPBOARD_BRIDGE_H_
#define RUNNER_SHARE_CLIPBOARD_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <cstdint>
#include <memory>
#include <vector>

// Handles `ssb_runner.share` MethodChannel calls on Windows, writing both PNG
// and CF_DIB formats to the Win32 clipboard so desktop chat apps paste cleanly.
class ShareClipboardBridge {
 public:
  ShareClipboardBridge(flutter::BinaryMessenger* messenger, HWND owner_window);
  ~ShareClipboardBridge() = default;

  ShareClipboardBridge(const ShareClipboardBridge&) = delete;
  ShareClipboardBridge& operator=(const ShareClipboardBridge&) = delete;

 private:
  bool CopyPng(const std::vector<uint8_t>& png_bytes) const;

  HWND owner_window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_SHARE_CLIPBOARD_BRIDGE_H_
