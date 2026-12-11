// Entry point compiled by tool/web/builder/bin/build_web.dart into a
// content-hashed dedicated worker: `noise_bed_worker.<sha8>.js`.
// `tool/web/builder/bin/run_web_dev.dart` compiles the same source to
// `web/noise_bed_worker.js` for local development.
//
// The worker is created once per page and kept alive, so the script download,
// JS parse, JIT warm-up and the static calibration caches below are paid once
// instead of per render (design "web_first_launch_audio_sync_design.md" §2.1.3).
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

  external JSFunction get onmessage;

  external void postMessage(JSAny? message, [JSObject optionsOrTransfer]);
}

void main() {
  _scope.onmessage = ((web.MessageEvent event) {
    final raw = event.data;
    if (raw == null) return;

    var reply = JSObject();
    int? requestId;
    try {
      final message =
          jsonDecode((raw as JSString).toDart) as Map<String, dynamic>;
      requestId = (message['requestId'] as num?)?.toInt();
      final config = SsbSimConfig.fromJson(
        (message['config'] as Map).cast<String, dynamic>(),
      );
      final durationMs = (message['durationMs'] as num).toInt();
      final pcm = SsbBasebandSimulator(config)
          .renderLoopPcm(Duration(milliseconds: durationMs));
      final rms = pcmRms(pcm);

      reply = JSObject();
      if (requestId != null) {
        reply.setProperty('requestId'.toJS, requestId.toJS);
      }
      reply.setProperty('rms'.toJS, rms.toJS);
      final buffer = pcm.buffer;
      reply.setProperty('pcm'.toJS, buffer.toJS);
      _scope.postMessage(reply, <JSArrayBuffer>[buffer.toJS].toJS);
    } on Object catch (error) {
      // Report the failure against its own request so a newer request in
      // flight is never failed by an older one.
      final failure = JSObject();
      if (requestId != null) {
        failure.setProperty('requestId'.toJS, requestId.toJS);
      }
      failure.setProperty('error'.toJS, '$error'.toJS);
      _scope.postMessage(failure);
    }
  }).toJS;
}
