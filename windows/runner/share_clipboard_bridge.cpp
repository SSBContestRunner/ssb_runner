#include "share_clipboard_bridge.h"

#include <flutter/standard_method_codec.h>
#include <objbase.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <cstring>
#include <limits>

namespace {

constexpr char kChannelName[] = "ssb_runner.share";

HGLOBAL AllocateGlobalCopy(const void* data, size_t size) {
  if (size == 0) return nullptr;
  HGLOBAL handle = ::GlobalAlloc(GMEM_MOVEABLE, size);
  if (!handle) return nullptr;
  void* dst = ::GlobalLock(handle);
  if (!dst) {
    ::GlobalFree(handle);
    return nullptr;
  }
  std::memcpy(dst, data, size);
  ::GlobalUnlock(handle);
  return handle;
}

// Decodes PNG bytes via WIC into a bottom-up 32bpp BI_RGB CF_DIB HGLOBAL so
// legacy Win32 consumers (such as desktop WeChat / QQ) paste cleanly.
HGLOBAL BuildDibFromPng(const std::vector<uint8_t>& png_bytes) {
  Microsoft::WRL::ComPtr<IWICImagingFactory> factory;
  if (FAILED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory)))) {
    return nullptr;
  }

  HGLOBAL stream_mem = AllocateGlobalCopy(png_bytes.data(), png_bytes.size());
  if (!stream_mem) return nullptr;

  Microsoft::WRL::ComPtr<IStream> stream;
  if (FAILED(::CreateStreamOnHGlobal(stream_mem, TRUE, &stream))) {
    ::GlobalFree(stream_mem);
    return nullptr;
  }

  Microsoft::WRL::ComPtr<IWICBitmapDecoder> decoder;
  if (FAILED(factory->CreateDecoderFromStream(
          stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand, &decoder))) {
    return nullptr;
  }

  Microsoft::WRL::ComPtr<IWICBitmapFrameDecode> frame;
  if (FAILED(decoder->GetFrame(0, &frame))) {
    return nullptr;
  }

  Microsoft::WRL::ComPtr<IWICBitmapSource> bgr;
  if (FAILED(::WICConvertBitmapSource(GUID_WICPixelFormat32bppBGR, frame.Get(),
                                      &bgr))) {
    return nullptr;
  }

  UINT width = 0;
  UINT height = 0;
  if (FAILED(bgr->GetSize(&width, &height)) || width == 0 || height == 0 ||
      width > 8192 || height > 8192) {
    return nullptr;
  }

  const size_t stride = static_cast<size_t>(width) * 4;
  const size_t pixel_bytes = stride * static_cast<size_t>(height);
  if (pixel_bytes > static_cast<size_t>(std::numeric_limits<UINT>::max())) {
    return nullptr;
  }

  std::vector<uint8_t> top_down(pixel_bytes);
  if (FAILED(bgr->CopyPixels(nullptr, static_cast<UINT>(stride),
                             static_cast<UINT>(pixel_bytes),
                             top_down.data()))) {
    return nullptr;
  }

  const size_t total_size = sizeof(BITMAPINFOHEADER) + pixel_bytes;
  HGLOBAL dib = ::GlobalAlloc(GMEM_MOVEABLE, total_size);
  if (!dib) return nullptr;

  auto* dst = static_cast<uint8_t*>(::GlobalLock(dib));
  if (!dst) {
    ::GlobalFree(dib);
    return nullptr;
  }

  BITMAPINFOHEADER header{};
  header.biSize = sizeof(BITMAPINFOHEADER);
  header.biWidth = static_cast<LONG>(width);
  header.biHeight = static_cast<LONG>(height);
  header.biPlanes = 1;
  header.biBitCount = 32;
  header.biCompression = BI_RGB;
  header.biSizeImage = static_cast<DWORD>(pixel_bytes);
  std::memcpy(dst, &header, sizeof(header));

  // CF_DIB with positive biHeight stores scanlines bottom-to-top.
  uint8_t* dib_pixels = dst + sizeof(BITMAPINFOHEADER);
  for (UINT row = 0; row < height; ++row) {
    const uint8_t* src_row = top_down.data() + (height - 1 - row) * stride;
    std::memcpy(dib_pixels + row * stride, src_row, stride);
  }
  ::GlobalUnlock(dib);
  return dib;
}

}  // namespace

ShareClipboardBridge::ShareClipboardBridge(flutter::BinaryMessenger* messenger,
                                           HWND owner_window)
    : owner_window_(owner_window) {
  channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, kChannelName,
          &flutter::StandardMethodCodec::GetInstance());

  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        if (call.method_name() != "copyPng") {
          result->NotImplemented();
          return;
        }
        const auto* bytes =
            std::get_if<std::vector<uint8_t>>(call.arguments());
        if (!bytes || bytes->empty()) {
          result->Success(flutter::EncodableValue(false));
          return;
        }
        result->Success(flutter::EncodableValue(CopyPng(*bytes)));
      });
}

bool ShareClipboardBridge::CopyPng(
    const std::vector<uint8_t>& png_bytes) const {
  HGLOBAL png_handle = AllocateGlobalCopy(png_bytes.data(), png_bytes.size());
  if (!png_handle) return false;
  HGLOBAL dib_handle = BuildDibFromPng(png_bytes);

  if (!::OpenClipboard(owner_window_)) {
    ::GlobalFree(png_handle);
    if (dib_handle) ::GlobalFree(dib_handle);
    return false;
  }

  ::EmptyClipboard();
  bool copied = false;

  const UINT cf_png = ::RegisterClipboardFormatW(L"PNG");
  if (cf_png != 0 && ::SetClipboardData(cf_png, png_handle) != nullptr) {
    png_handle = nullptr;
    copied = true;
  }
  if (dib_handle != nullptr &&
      ::SetClipboardData(CF_DIB, dib_handle) != nullptr) {
    dib_handle = nullptr;
    copied = true;
  }

  ::CloseClipboard();
  if (png_handle) ::GlobalFree(png_handle);
  if (dib_handle) ::GlobalFree(dib_handle);
  return copied;
}
