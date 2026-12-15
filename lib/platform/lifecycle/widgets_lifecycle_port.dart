import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:ssb_runner/platform/lifecycle/app_lifecycle_port.dart';

/// [AppLifecyclePort] backed by `WidgetsBinding` and the hardware keyboard.
class WidgetsAppLifecyclePort implements AppLifecyclePort {
  _LifecycleObserver? _observer;
  RawKeyHandler? _keyHandler;

  @override
  void attach({
    required void Function(AppLifecyclePhase phase) onPhase,
    required RawKeyHandler onKey,
  }) {
    detach();
    final observer = _LifecycleObserver(onPhase);
    _observer = observer;
    bool keyHandler(KeyEvent event) => onKey(event);
    _keyHandler = keyHandler;
    WidgetsBinding.instance.addObserver(observer);
    ServicesBinding.instance.keyboard.addHandler(keyHandler);
  }

  @override
  void detach() {
    final observer = _observer;
    if (observer != null) {
      WidgetsBinding.instance.removeObserver(observer);
      _observer = null;
    }
    final keyHandler = _keyHandler;
    if (keyHandler != null) {
      ServicesBinding.instance.keyboard.removeHandler(keyHandler);
      _keyHandler = null;
    }
  }
}

class _LifecycleObserver with WidgetsBindingObserver {
  const new(this._onPhase);

  final void Function(AppLifecyclePhase phase) _onPhase;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _onPhase(switch (state) {
      AppLifecycleState.resumed => AppLifecyclePhase.resumed,
      AppLifecycleState.inactive => AppLifecyclePhase.inactive,
      AppLifecycleState.paused => AppLifecyclePhase.paused,
      AppLifecycleState.hidden => AppLifecyclePhase.hidden,
      AppLifecycleState.detached => AppLifecyclePhase.detached,
    });
  }
}
