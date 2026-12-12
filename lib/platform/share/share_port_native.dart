import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

import 'package:ssb_runner/platform/share/share_result.dart';

export 'share_result.dart';

/// Channel implemented by the macOS and Windows runners; Linux uses CLI tools.
const MethodChannel _channel = MethodChannel('ssb_runner.share');

/// Asks for a destination with the system save dialog, then writes the PNG.
Future<ShareSaveResult?> savePngFile({
  required String suggestedName,
  required Uint8List bytes,
}) async {
  final target = await getSaveLocation(
    suggestedName: suggestedName,
    acceptedTypeGroups: [
      const XTypeGroup(label: 'PNG image', extensions: ['png']),
    ],
  );
  if (target == null) {
    return null;
  }

  await File(target.path).writeAsBytes(bytes, flush: true);
  return ShareSaveResult(displayName: target.path, path: target.path);
}

/// Puts the PNG on the system clipboard.
///
/// macOS and Windows implement `copyPng` natively; Linux shell-outs to
/// `wl-copy`/`xclip`, which are the only reliable image-aware clipboard tools
/// in a typical desktop session.
Future<ShareCopyStatus> copyPngToClipboard(Uint8List bytes) async {
  if (Platform.isLinux) {
    return await _copyWithLinuxTool(bytes);
  }
  try {
    final copied = await _channel.invokeMethod<bool>('copyPng', bytes);
    return copied == true ? ShareCopyStatus.copied : ShareCopyStatus.failed;
  } on MissingPluginException {
    return ShareCopyStatus.unsupported;
  } on Object catch (_) {
    return ShareCopyStatus.failed;
  }
}

Future<ShareCopyStatus> _copyWithLinuxTool(Uint8List bytes) async {
  const tools = <(String, List<String>)>[
    ('wl-copy', ['--type', 'image/png']),
    ('xclip', ['-selection', 'clipboard', '-t', 'image/png']),
  ];
  for (final (executable, arguments) in tools) {
    try {
      final process = await Process.start(executable, arguments);
      unawaited(process.stdout.drain<void>());
      unawaited(process.stderr.drain<void>());
      process.stdin.add(bytes);
      await process.stdin.close();
      final exitCode = await process.exitCode.timeout(
        const Duration(seconds: 3),
      );
      if (exitCode == 0) {
        return ShareCopyStatus.copied;
      }
    } on Object catch (_) {
      continue;
    }
  }
  return ShareCopyStatus.unsupported;
}
