import Cocoa
import FlutterMacOS

/// Copies PNG bytes to the macOS general pasteboard without external native plugins.
final class ShareClipboardBridge: NSObject {
  private let channel: FlutterMethodChannel

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "ssb_runner.share",
      binaryMessenger: messenger
    )
    super.init()

    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "copyPng":
        guard let typed = call.arguments as? FlutterStandardTypedData else {
          result(false)
          return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let ok = pasteboard.setData(typed.data, forType: .png)
        result(ok)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
