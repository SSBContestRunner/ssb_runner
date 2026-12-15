import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/state/contest_providers.dart';

/// Pauses a running contest when the page is hidden or frozen by the browser.
///
/// A browser tab can be hidden or frozen at any time, and Flutter stops
/// delivering timers and audio callbacks. The run is paused instead of
/// pretending it kept going; resuming is an explicit action.
class MainPagePauseGuard extends ConsumerStatefulWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<MainPagePauseGuard> createState() => _MainPagePauseGuardState();
}

class _MainPagePauseGuardState extends ConsumerState<MainPagePauseGuard> {
  late final AppLifecycleListener _listener;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onHide: _pause, onPause: _pause);
  }

  void _pause() {
    if (!PlatformCapabilities.pausesWhenHidden || !mounted) {
      return;
    }
    ref.read(contestManagerProvider).pauseContest(reason: 'hidden');
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
