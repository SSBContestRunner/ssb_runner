import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:ssb_runner/platform/share/share_result.dart';
import 'package:web/web.dart' as web;

export 'share_result.dart';

/// Starts a browser download for the poster PNG.
Future<ShareSaveResult?> savePngFile({
  required String suggestedName,
  required Uint8List bytes,
}) async {
  final blob = web.Blob(
    <JSAny>[bytes.toJS].toJS,
    web.BlobPropertyBag(type: 'image/png'),
  );
  final url = web.URL.createObjectURL(blob);

  final anchor = web.document.createElement('a') as web.HTMLAnchorElement
    ..href = url
    ..download = suggestedName
    ..style.display = 'none';

  web.document.body?.appendChild(anchor);
  anchor
    ..click()
    ..remove();

  // Revoking immediately can cancel the download in some browsers.
  unawaited(
    Future<void>.delayed(const Duration(seconds: 1), () {
      web.URL.revokeObjectURL(url);
    }),
  );

  return ShareSaveResult(displayName: suggestedName);
}

/// Copies the PNG with the async Clipboard API.
///
/// Requires a secure context; the caller falls back to Save PNG when the
/// browser refuses the write.
Future<ShareCopyStatus> copyPngToClipboard(Uint8List bytes) async {
  if (!web.ClipboardItem.supports('image/png')) {
    return ShareCopyStatus.unsupported;
  }
  try {
    final blob = web.Blob(
      <JSAny>[bytes.toJS].toJS,
      web.BlobPropertyBag(type: 'image/png'),
    );
    final items = <web.ClipboardItem>[
      web.ClipboardItem({'image/png': blob}.jsify()! as JSObject),
    ].toJS;
    await web.window.navigator.clipboard.write(items).toDart;
    return ShareCopyStatus.copied;
  } on Object catch (_) {
    return ShareCopyStatus.failed;
  }
}
