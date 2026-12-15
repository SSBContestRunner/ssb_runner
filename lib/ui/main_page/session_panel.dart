import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/ui/main_page/session/session_card_body.dart';

/// Session card next to the console: status, timer, score and run controls.
class SessionPanel extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      SessionCardBody(phase: ref.watch(sessionPhaseProvider));
}
