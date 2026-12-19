import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_log_providers.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_result_row.dart';
import 'package:toastification/toastification.dart';

class QsoRecordList extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<QsoRecordList> createState() {
    return _QsoResultListState();
  }
}

class _QsoResultListState extends ConsumerState<QsoRecordList> {
  final _controller = ScrollController();

  void _setupAutoScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_controller.hasClients) {
        return;
      }
      _controller.jumpTo(_controller.position.maxScrollExtent);
    });
  }

  QsoRowEmphasis _emphasisOf(
    QsoResult item,
    int index,
    int count,
    int? playingId,
  ) {
    if (playingId == item.id) {
      return QsoRowEmphasis.playing;
    }
    return index == count - 1 ? QsoRowEmphasis.latest : QsoRowEmphasis.none;
  }

  void _showNotice(BuildContext context, QsoVoiceReplayNotice notice) {
    final l10n = AppLocalizations.of(context);
    final text = switch (notice.kind) {
      QsoVoiceReplayNoticeKind.interrupted =>
        notice.blind
            ? l10n.replayInterruptedGeneric
            : l10n.replayInterrupted(notice.fromCall, notice.toCall),
      QsoVoiceReplayNoticeKind.stopped =>
        notice.blind
            ? l10n.replayStoppedGeneric
            : l10n.replayStopped(notice.fromCall),
      QsoVoiceReplayNoticeKind.failed => l10n.replayFailedGeneric,
    };
    toastification.show(
      title: Text(text),
      type: ToastificationType.info,
      style: ToastificationStyle.fillColored,
      autoCloseDuration: const Duration(seconds: 2),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(qsoVoiceReplayProvider.select((state) => state.notice), (
      previous,
      notice,
    ) {
      if (notice != null && notice.seq != previous?.seq) {
        _showNotice(context, notice);
      }
    });

    final qsos = ref.watch(qsoRecordListProvider);
    _setupAutoScroll();
    if (qsos.isEmpty) {
      return const SizedBox.expand();
    }

    final playback = ref.watch(qsoVoiceReplayProvider);
    final notifier = ref.read(qsoVoiceReplayProvider.notifier);
    return Scrollbar(
      controller: _controller,
      child: ListView.builder(
        controller: _controller,
        itemBuilder: (context, index) {
          final item = qsos[index];
          return QsoRecordRow(
            item: item,
            emphasis: _emphasisOf(item, index, qsos.length, playback.playingId),
            onReplay: item.canReplay ? () => notifier.play(item) : null,
          );
        },
        itemCount: qsos.length,
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}
