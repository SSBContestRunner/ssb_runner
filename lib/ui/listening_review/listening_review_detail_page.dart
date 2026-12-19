import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/input/input_isolation.dart';
import 'package:ssb_runner/state/listening_review/practice_run_detail_providers.dart';
import 'package:ssb_runner/state/listening_review/qso_voice_replay_notifier.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';
import 'package:ssb_runner/ui/listening_review/detail_panel.dart';
import 'package:ssb_runner/ui/listening_review/detail_top_bar.dart';
import 'package:ssb_runner/ui/listening_review/listening_review_format.dart';
import 'package:ssb_runner/ui/listening_review/qso_mark_failure_toaster.dart';

class ListeningReviewDetailPage extends ConsumerStatefulWidget {
  const new({super.key, required this.runId, required this.filter});

  final String runId;
  final PracticeRunFilter filter;

  @override
  ConsumerState<ListeningReviewDetailPage> createState() =>
      _ListeningReviewDetailPageState();
}

class _ListeningReviewDetailPageState
    extends ConsumerState<ListeningReviewDetailPage> {
  late String _runId = widget.runId;

  /// Held directly so `dispose` can stop a replay without touching `ref`,
  /// which Riverpod forbids once the element is being unmounted.
  late final QsoVoiceReplayNotifier _replay;

  @override
  void initState() {
    super.initState();
    _replay = ref.read(qsoVoiceReplayProvider.notifier);
    enterReviewInputIsolation();
  }

  @override
  void dispose() {
    final replay = _replay;
    final runId = _runId;
    scheduleMicrotask(() => replay.stopIfOwnedBy(runId));
    leaveReviewInputIsolation();
    super.dispose();
  }

  void _switchRun(String? next) {
    if (next == null || next == _runId) return;
    ref.read(qsoVoiceReplayProvider.notifier).stop();
    setState(() => _runId = next);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final entryAsync = ref.watch(practiceRunEntryProvider(_runId));
    final neighborsAsync = ref.watch(
      practiceRunNeighborsProvider(
        PracticeRunNeighborsQuery(runId: _runId, filter: widget.filter),
      ),
    );
    ref.listen(
      qsoVoiceReplayProvider.select((state) => state.playback.failure),
      (previous, next) {
        if (next != null && next != previous) {
          showReplayFailureIfAny(context, l10n, next);
        }
      },
    );
    final neighbors = neighborsAsync.value;
    final entry = entryAsync.value;
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                DetailTopBar(
                  timeLabel: entry == null
                      ? ''
                      : formatPracticeRunTime(
                          context,
                          entry.summary.schedule,
                          l10n,
                        ),
                  navigation: DetailNavigation(
                    earlier: neighbors?.earlier,
                    newer: neighbors?.newer,
                    onEarlier: neighbors?.earlier == null
                        ? null
                        : () => _switchRun(neighbors?.earlier),
                    onNewer: neighbors?.newer == null
                        ? null
                        : () => _switchRun(neighbors?.newer),
                  ),
                  onBack: () => Navigator.of(context).pop(),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: DetailPanel(runId: _runId, filter: widget.filter),
                  ),
                ),
              ],
            ),
            const QsoMarkFailureToaster(),
          ],
        ),
      ),
    );
  }
}
