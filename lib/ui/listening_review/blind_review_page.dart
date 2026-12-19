import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/input/input_isolation.dart';
import 'package:ssb_runner/state/listening_review/practice_run_mark_controller.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_notifier.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_state.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';
import 'package:ssb_runner/ui/listening_review/blind_playback_widgets.dart';
import 'package:ssb_runner/ui/listening_review/blind_review_widgets.dart';
import 'package:ssb_runner/ui/listening_review/qso_mark_star_button.dart';
import 'package:ssb_runner/ui/listening_review/review_playback_actions.dart';
import 'package:toastification/toastification.dart';

class BlindReviewPage extends ConsumerStatefulWidget {
  const new({
    super.key,
    required this.runId,
    required this.rows,
    required this.contestId,
  });

  final String runId;
  final List<QsoResult> rows;
  final String? contestId;

  @override
  ConsumerState<BlindReviewPage> createState() => _BlindReviewPageState();
}

class _BlindReviewPageState extends ConsumerState<BlindReviewPage> {
  final TextEditingController _input = TextEditingController();
  final FocusNode _inputFocus = FocusNode(debugLabel: 'blindReviewInput');
  final FocusScopeNode _scopeNode = FocusScopeNode(
    debugLabel: 'blindReviewScope',
  );
  int _index = 0;
  bool _revealed = false;
  bool _completed = false;

  QsoResult get _row => widget.rows[_index];

  /// Held directly so `dispose` can stop a replay without touching `ref`,
  /// which Riverpod forbids once the element is being unmounted.
  late final QsoVoiceReplayNotifier _replay;

  @override
  void initState() {
    super.initState();
    _replay = ref.read(qsoVoiceReplayProvider.notifier);
    enterReviewInputIsolation();
    _completed = widget.rows.isEmpty;
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusInput());
  }

  void _focusInput() {
    if (!mounted || _revealed || _completed) return;
    _scopeNode.requestFocus(_inputFocus);
  }

  @override
  void dispose() {
    final replay = _replay;
    final runId = widget.runId;
    scheduleMicrotask(() => replay.stopIfOwnedBy(runId));
    leaveReviewInputIsolation();
    _input.dispose();
    _inputFocus.dispose();
    _scopeNode.dispose();
    super.dispose();
  }

  void _playCurrent({bool restart = false}) {
    final row = _row;
    if (!restart && ref.read(qsoVoiceReplayProvider).key == _keyFor(row)) {
      ref.read(qsoVoiceReplayProvider.notifier).stop();
      return;
    }
    playReviewRecord(context, ref, (
      runId: widget.runId,
      row: row,
      content: ReplayContent.callOnly,
      contestId: widget.contestId,
      blind: true,
      forceRestart: restart,
    ));
  }

  QsoVoiceReplayKey _keyFor(QsoResult row) => QsoVoiceReplayKey(
    runId: widget.runId,
    qsoId: row.id,
    content: ReplayContent.callOnly,
    call: row.correctCall,
  );

  void _reveal() {
    if (_revealed) return;
    setState(() => _revealed = true);
  }

  void _next() {
    ref.read(qsoVoiceReplayProvider.notifier).stop();
    if (_index >= widget.rows.length - 1) {
      setState(() => _completed = true);
      return;
    }
    setState(() {
      _index++;
      _revealed = false;
      _input.clear();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusInput());
  }

  void _exit() {
    ref.read(qsoVoiceReplayProvider.notifier).stop();
    Navigator.of(context).pop();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!_isSubmitKey(event) || _completed) return KeyEventResult.ignored;
    if (_revealed || _isComposing()) return KeyEventResult.ignored;
    _reveal();
    return KeyEventResult.handled;
  }

  bool _isSubmitKey(KeyEvent event) =>
      event is KeyDownEvent &&
      (event.logicalKey == LogicalKeyboardKey.enter ||
          event.logicalKey == LogicalKeyboardKey.numpadEnter);

  bool _isComposing() {
    final value = _input.value;
    return value.isComposingRangeValid && !value.composing.isCollapsed;
  }

  void _listenNotices(BuildContext context) {
    ref.listen(qsoVoiceReplayProvider.select((state) => state.notice), (
      previous,
      next,
    ) {
      if (next == null || next.seq == previous?.seq) return;
      final l10n = AppLocalizations.of(context);
      final text = switch (next.kind) {
        QsoVoiceReplayNoticeKind.interrupted => l10n.replayInterruptedGeneric,
        QsoVoiceReplayNoticeKind.stopped => l10n.replayStoppedGeneric,
        QsoVoiceReplayNoticeKind.failed => l10n.replayFailedGeneric,
      };
      toastification.show(
        title: Text(text),
        type: ToastificationType.info,
        style: ToastificationStyle.fillColored,
        autoCloseDuration: const Duration(seconds: 2),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    _listenNotices(context);
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      body: SafeArea(
        child: FocusScope(
          node: _scopeNode,
          autofocus: true,
          child: Focus(
            onKeyEvent: _onKey,
            child: Column(
              children: [
                BlindReviewHeader(
                  progress: widget.rows.isEmpty
                      ? ''
                      : l10n.blindProgress(
                          (_index + 1).clamp(1, widget.rows.length),
                          widget.rows.length,
                        ),
                  onExit: _exit,
                ),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 620),
                        child: _completed
                            ? BlindCompletedCard(onExit: _exit)
                            : _buildQuestion(context, l10n, scheme),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQuestion(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) => Semantics(
    label: _revealed ? l10n.blindRevealedSemantics : l10n.blindHiddenSemantics,
    explicitChildNodes: true,
    child: Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          BlindQuestionPlayback(
            state: (
              row: _row,
              contestId: widget.contestId,
              revealed: _revealed,
            ),
            actions: (
              play: _playCurrent,
              replay: () => _playCurrent(restart: true),
            ),
          ),
          const SizedBox(height: 14),
          if (_revealed)
            BlindAnswerView(row: _row)
          else
            BlindTemporaryInput(controller: _input, focusNode: _inputFocus),
          const SizedBox(height: 14),
          _buildQuestionActions(l10n),
        ],
      ),
    ),
  );

  Widget _buildQuestionActions(AppLocalizations l10n) => Row(
    children: [
      QsoMarkStarButton(
        target: QsoMarkKey(runId: _row.runId, qsoId: _row.id),
        appearance: (
          marked: _row.isMarked,
          size: 22.0,
          hitSize: 40.0,
          semanticLabelSuffix: null,
        ),
      ),
      const Spacer(),
      if (!_revealed)
        FilledButton.icon(
          key: const Key('blindRevealButton'),
          onPressed: _reveal,
          icon: const Icon(Icons.visibility_outlined, size: 18),
          label: Text(l10n.blindReveal),
        )
      else
        FilledButton(
          key: const Key('blindNextButton'),
          onPressed: _next,
          child: Text(
            _index >= widget.rows.length - 1
                ? l10n.blindFinish
                : l10n.blindNext,
          ),
        ),
    ],
  );
}
