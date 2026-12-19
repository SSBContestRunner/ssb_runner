import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/ui/listening_review/qso_mark_failure_toaster.dart';
import 'package:ssb_runner/ui/main_page/app_topbar.dart';
import 'package:ssb_runner/ui/main_page/audio_monitor_widgets.dart';
import 'package:ssb_runner/ui/main_page/main_page_pause_guard.dart';
import 'package:ssb_runner/ui/main_page/qso_console.dart';
import 'package:ssb_runner/ui/main_page/qso_log_panel.dart';
import 'package:ssb_runner/ui/main_page/rules_card.dart';
import 'package:ssb_runner/ui/main_page/session_panel.dart';
import 'package:ssb_runner/ui/main_page/training_review_overlay.dart';
import 'package:ssb_runner/ui/main_page/voice_warm_up_chip.dart';

/// Visual composition of the main page below the app scope.
class MainPageLayout extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    return MainPagePauseGuard(
      child: Stack(
        children: [
          const Column(
            children: [
              AppTopbar(),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: _ConsoleGrid(),
                ),
              ),
            ],
          ),
          const TrainingReviewOverlay(),
          const VoiceWarmUpChip(),
          const QsoMarkFailureToaster(),
          const SettlementFailureToaster(),
          buildAudioAlertToaster(),
        ],
      ),
    );
  }
}

class _ConsoleGrid extends StatelessWidget {
  const new();

  /// Narrowest console width that keeps every fixed column readable.
  ///
  /// Below it the page scrolls horizontally instead of shrinking the log into
  /// an unreadable column; the browser window is not under our control the way
  /// the desktop minimum window size is.
  static const double minWidth = 1000;

  @override
  Widget build(BuildContext context) {
    final windowWidth = MediaQuery.sizeOf(context).width;
    final needsHorizontalScroll = windowWidth < minWidth;

    // Both width tiers must keep the exact same widget hierarchy: swapping the
    // root type at the threshold would unmount QsoConsole, SessionPanel and the
    // log, discarding input drafts, focus and scroll positions, and forcing a
    // re-subscription to the console streams.
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: needsHorizontalScroll
              ? null
              : const NeverScrollableScrollPhysics(),
          child: SizedBox(
            width: needsHorizontalScroll ? minWidth : constraints.maxWidth,
            height: constraints.maxHeight.isFinite
                ? constraints.maxHeight
                : null,
            child: _buildGrid(
              context,
              needsHorizontalScroll ? minWidth : windowWidth,
            ),
          ),
        );
      },
    );
  }

  Widget _buildGrid(BuildContext context, double windowWidth) {
    // The session card owns the fixed track on the right; the log column on
    // the left is Expanded and takes whatever is left. At the 1024 minimum,
    // the English timer labels need a 362dp card (113.4dp for
    // "Remaining 00:00:00" plus 12dp slack in its 2/5 share of the row), so
    // 372 keeps the label intact and shortens the log column instead. The
    // wider tiers grow the card just enough to stay comfortable.
    final sideWidth = windowWidth <= 1060
        ? 372.0
        : windowWidth <= 1180
        ? 384.0
        : 396.0;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Expanded(
          child: Column(
            children: [
              Expanded(child: QsoLogPanel()),
              SizedBox(height: 12),
              QsoConsole(),
            ],
          ),
        ),
        const SizedBox(width: 14),
        SizedBox(
          width: sideWidth,
          child: const Column(
            children: [
              Expanded(child: SessionPanel()),
              SizedBox(height: 12),
              RulesCard(),
            ],
          ),
        ),
      ],
    );
  }
}
