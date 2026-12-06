// Entry point compiled by tool/web/build_web.dart into a content-hashed
// dedicated worker: `noise_bed_worker.<sha8>.js`.
//
// It reuses the exact same pure-Dart complex-baseband simulator as the app, so
// the bed is sample-identical whether it was rendered on the UI thread, in a
// native isolate or in this worker.

import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/audio/ssb_baseband_sim.dart';
import 'package:web/web.dart' as web;

@JS('self')
external _WorkerScope get _scope;

extension type _WorkerScope._(JSObject _) implements JSObject {
  external set onmessage(JSFunction value);

  external void postMessage(JSAny? message, [JSObject optionsOrTransfer]);
}

void main() {
  _scope.onmessage = ((web.MessageEvent event) {
    final raw = event.data;
    if (raw == null) return;
    final message = jsonDecode((raw as JSString).toDart) as Map<String, dynamic>;
    final config = SsbSimConfig.fromJson(
      (message['config'] as Map).cast<String, dynamic>(),
    );
    final durationMs = (message['durationMs'] as num).toInt();
    final pcm = SsbBasebandSimulator(
      config,
    ).renderLoopPcm(Duration(milliseconds: durationMs));
    final rms = pcmRms(pcm);

    final reply = JSObject();
    reply.setProperty('rms'.toJS, rms.toJS);
    final buffer = pcm.buffer;
    reply.setProperty('pcm'.toJS, buffer.toJS);
    _scope.postMessage(reply, <JSArrayBuffer>[buffer.toJS].toJS);
  }).toJS;
}
