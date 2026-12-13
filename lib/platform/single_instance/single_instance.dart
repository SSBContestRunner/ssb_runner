// Single-instance coordination for the browser build.
//
// Native builds are single-process; the web build only starts the app on the
// page that owns the Web Lock, and this port is the bridge between that
// coordinator and the Flutter page
// (docs/design/web_single_instance_design.md).
export 'single_instance_native.dart'
    if (dart.library.js_interop) 'single_instance_web.dart';
export 'single_instance_state.dart';
