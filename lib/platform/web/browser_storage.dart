import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

JSObject? _storageManager() {
  final storage = (web.window.navigator as JSObject).getProperty<JSObject?>(
    'storage'.toJS,
  );
  return storage;
}

/// Reads the origin's storage quota and usage, or null when unavailable.
Future<({int? quota, int? usage})?> browserStorageEstimate() async {
  try {
    final storage = _storageManager();
    if (storage == null) {
      return null;
    }

    final estimate = await storage
        .callMethod<JSPromise<JSObject>>('estimate'.toJS)
        .toDart;
    return (
      quota: estimate.getProperty<JSNumber?>('quota'.toJS)?.toDartInt,
      usage: estimate.getProperty<JSNumber?>('usage'.toJS)?.toDartInt,
    );
  } on Object catch (_) {
    return null;
  }
}

/// Share of the quota in use, or null when it cannot be computed.
double? storageUsedFraction(({int? quota, int? usage})? estimate) {
  final quota = estimate?.quota;
  final usage = estimate?.usage;
  if (quota == null || usage == null || quota <= 0) {
    return null;
  }
  return usage / quota;
}

/// Requests persistent storage. Returns null when the API is unavailable.
Future<bool?> requestPersistentStorage() async {
  try {
    final storage = _storageManager();
    if (storage == null) {
      return null;
    }

    final granted = await storage
        .callMethod<JSPromise<JSBoolean>>('persist'.toJS)
        .toDart;
    return granted.toDart;
  } on Object catch (_) {
    return null;
  }
}

/// Whether the document is cross-origin isolated, which is what enables the
/// multi-threaded SoLoud AudioWorklet backend.
bool get isCrossOriginIsolated => web.window.crossOriginIsolated;
