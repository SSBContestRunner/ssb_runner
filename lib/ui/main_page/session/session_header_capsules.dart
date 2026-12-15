import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/ui/main_page/challenge_display_info.dart';
import 'package:ssb_runner/ui/main_page/challenge_status_capsule.dart';
import 'package:ssb_runner/ui/main_page/replay_armed_banner.dart';
import 'package:ssb_runner/ui/main_page/replay_status_capsule.dart';
import 'package:ssb_runner/ui/main_page/session/session_card_view.dart';
import 'package:ssb_runner/ui/main_page/session/session_status_chip.dart';

/// Which optional capsules fit in the session header title row.
class SessionHeaderCapsules {
  const new({
    required this.showTime,
    required this.showChallengeTarget,
    required this.compactStatus,
  });

  const new none()
    : showTime = false,
      showChallengeTarget = false,
      compactStatus = false;

  /// Measures the header row and decides which capsule detail survives.
  factory fit({
    required BuildContext context,
    required SessionCardView view,
    required double available,
    required TextStyle? titleStyle,
  }) {
    final replay = view.arming.pendingReplay;
    final challenge = view.arming.displayChallenge;
    if (replay == null && challenge == null) {
      return const SessionHeaderCapsules.none();
    }

    final metrics = _metricsFor(
      context,
      view,
      available: available,
      titleStyle: titleStyle,
    );
    final replayFit = replay == null
        ? const _CapsuleFit(showDetail: false, compactStatus: false)
        : _fitReplay(context, metrics, replay);
    final challengeFit = challenge == null
        ? const _CapsuleFit(showDetail: false, compactStatus: false)
        : _fitChallenge(context, metrics, challenge);

    return SessionHeaderCapsules(
      showTime: replayFit.showDetail,
      showChallengeTarget: challengeFit.showDetail,
      compactStatus: replayFit.compactStatus || challengeFit.compactStatus,
    );
  }

  /// False when the replay capsule cannot fit the armed-at time.
  final bool showTime;

  /// False when the challenge capsule cannot fit the target score.
  final bool showChallengeTarget;

  /// True when the status chip has to drop its label to make room.
  final bool compactStatus;

  static _HeaderMetrics _metricsFor(
    BuildContext context,
    SessionCardView view, {
    required double available,
    required TextStyle? titleStyle,
  }) {
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    final l10n = AppLocalizations.of(context);
    return (
      budget: available - 2,
      titleWidth: measureText(l10n.sessionTitle, titleStyle, scaler, direction),
      statusWidth: SessionStatusChip.widthFor(
        context: context,
        status: view.status,
      ),
      compactStatusWidth: SessionStatusChip.compactWidthFor(view.status),
      scaler: scaler,
      direction: direction,
      l10n: l10n,
    );
  }

  static _CapsuleFit _fitReplay(
    BuildContext context,
    _HeaderMetrics metrics,
    PendingReplay pending,
  ) {
    final capsule = ReplayStatusCapsule.metricsOf(context);
    return _fitCapsule(
      metrics,
      capsule.measureWidth(label: metrics.l10n.replayStatusChip),
      capsule.measureWidth(
        label: metrics.l10n.replayStatusChip,
        value: formatReplayArmedTimeOnly(context, pending.armedAtUtc),
      ),
    );
  }

  static _CapsuleFit _fitChallenge(
    BuildContext context,
    _HeaderMetrics metrics,
    ChallengeDisplayInfo challenge,
  ) {
    final capsule = ChallengeStatusCapsule.metricsOf(context);
    return _fitCapsule(
      metrics,
      capsule.measureWidth(label: metrics.l10n.challengeStatusChip),
      capsule.measureWidth(
        label: metrics.l10n.challengeStatusChip,
        value: challengeTargetCapsuleText(metrics.l10n, challenge),
      ),
    );
  }

  static _CapsuleFit _fitCapsule(
    _HeaderMetrics metrics,
    double capsuleWidth,
    double capsuleDetailWidth,
  ) {
    // A replay or challenge capsule is the only status item that can carry
    // extra details, so it yields first when the title row is tight.
    var showDetail = false;
    var compactStatus = false;
    if (metrics.titleWidth + 8 + metrics.statusWidth + 6 + capsuleDetailWidth <=
        metrics.budget) {
      showDetail = true;
    } else if (metrics.titleWidth + 8 + metrics.statusWidth + 6 + capsuleWidth >
        metrics.budget) {
      compactStatus = true;
    }
    compactStatus =
        compactStatus ||
        metrics.titleWidth + 8 + metrics.compactStatusWidth + 6 + capsuleWidth >
            metrics.budget;
    return _CapsuleFit(showDetail: showDetail, compactStatus: compactStatus);
  }
}

/// Where the capsule detail or the chip label has to be dropped.
class _CapsuleFit {
  const new({required this.showDetail, required this.compactStatus});

  final bool showDetail;
  final bool compactStatus;
}

typedef _HeaderMetrics = ({
  double budget,
  double titleWidth,
  double statusWidth,
  double compactStatusWidth,
  TextScaler scaler,
  TextDirection direction,
  AppLocalizations l10n,
});
