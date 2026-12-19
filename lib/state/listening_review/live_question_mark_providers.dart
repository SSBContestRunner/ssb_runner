import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_run/state_machine/single_call/single_call_run_state.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/qso_console_providers.dart';

/// In-memory star state of the question currently being worked.
final currentQuestionMarkProvider =
    NotifierProvider<_CurrentQuestionMarkNotifier, bool>(
      _CurrentQuestionMarkNotifier.new,
    );

class _CurrentQuestionMarkNotifier extends Notifier<bool> {
  @override
  bool build() {
    final manager = ref.watch(contestManagerProvider);
    final subscription = manager.questionMarks.stream.listen((marked) {
      if (ref.mounted) state = marked;
    });
    ref.onDispose(() => unawaited(subscription.cancel()));
    return manager.questionMarks.marked;
  }

  void toggle() {
    ref.read(contestManagerProvider).toggleQuestionMark();
  }
}

/// Whether the draft star may still be changed for the current question.
final canEditQuestionMarkProvider = Provider<bool>((ref) {
  final phase = ref.watch(sessionPhaseProvider);
  if (phase != ContestSessionPhase.running) return false;
  final state = ref.watch(qsoConsoleStateProvider);
  if (state.state == null) return false;
  return state.state is! SigningOff && state.state is! SpSigningOff;
});
