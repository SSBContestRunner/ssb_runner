import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:ssb_runner/platform/single_instance/single_instance_state.dart';

/// The coordinator that lives in `web/index.html`, installed on `__ssb`.
JSObject? get _host {
  final ssb = globalContext['__ssb'];
  if (ssb == null || ssb.isUndefinedOrNull) {
    return null;
  }
  final host = (ssb as JSObject)['singleInstance'];
  if (host == null || host.isUndefinedOrNull) {
    return null;
  }
  return host as JSObject;
}

/// Hands the page's shutdown path and challenge receiver to the coordinator.
///
/// Both run on the page that holds the Web Lock. The coordinator calls them
/// only after the waiting tab has queued its own lock request, so returning
/// from [shutdown] is what releases the instance.
void installSingleInstanceHandlers({
  required SingleInstanceShutdown shutdown,
  required SingleInstanceChallengeHandler offerChallenge,
}) {
  final host = _host;
  if (host == null) {
    return;
  }
  host.callMethod(
    'attach'.toJS,
    (() => _runShutdown(shutdown).toJS).toJS,
    ((JSString payload) => _runChallenge(offerChallenge, payload).toJS).toJS,
    // Phase 2 preview handoff calls the same read-only receiver. Old cached
    // bundles only attach two callbacks, so the coordinator advertises no
    // preview capability until this third callback is present.
    ((JSString payload) => _runChallenge(offerChallenge, payload).toJS).toJS,
  );
}

/// Publishes the running page state so a waiting tab can decide on takeover.
void setSingleInstanceState(SingleInstanceState state) {
  final host = _host;
  if (host == null) {
    return;
  }
  host.callMethod('setState'.toJS, state.name.toJS);
}

Future<JSAny?> _runShutdown(SingleInstanceShutdown shutdown) async {
  await shutdown();
  return null;
}

Future<JSAny?> _runChallenge(
  SingleInstanceChallengeHandler offerChallenge,
  JSString payload,
) async {
  return offerChallenge(payload.toDart).toJS as JSAny?;
}
