import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/ui/main_page/capsule_metrics.dart';
import 'package:ssb_runner/ui/main_page/replay_armed_banner.dart';
import 'package:ssb_runner/ui/main_page/replay_details_panel.dart';

/// Header capsule that opens the anchored replay-details popover.
///
/// The card reserves no body height: the popover lives in the [Overlay] and is
/// positioned below the capsule, so opening it never moves the timer.
class ReplayStatusCapsule extends StatefulWidget {
  const new({
    super.key,
    required this.pending,
    required this.duration,
    this.showTime = true,
  });

  final PendingReplay pending;
  final int duration;

  /// False when the header row cannot fit the armed-at time.
  final bool showTime;

  /// Gap between the capsule and its popover.
  static const double panelGap = 6;

  /// Text styles and layout this capsule measures itself with.
  static CapsuleMetrics metricsOf(BuildContext context) => CapsuleMetrics(
    labelStyle: _labelStyle(context),
    valueStyle: _timeStyle(context),
    textScaler: MediaQuery.textScalerOf(context),
    textDirection: Directionality.of(context),
  );

  static TextStyle? _labelStyle(BuildContext context) =>
      Theme.of(context).textTheme.labelSmall?.copyWith(
        color: Theme.of(context).colorScheme.primary,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.2,
      );

  static TextStyle? _timeStyle(BuildContext context) => Theme.of(context)
      .textTheme
      .labelSmall
      ?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        letterSpacing: 0.2,
      );

  @override
  State<ReplayStatusCapsule> createState() => _ReplayStatusCapsuleState();
}

class _ReplayStatusCapsuleState extends State<ReplayStatusCapsule> {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  final Object _tapGroup = Object();
  final FocusNode _capsuleFocus = FocusNode(debugLabel: 'replayCapsule');
  final FocusNode _panelFocus = FocusNode(debugLabel: 'replayPanel');
  bool _open = false;
  bool _showFocusRing = false;

  /// Hover/press drive the *pill* highlight. The 48dp InkWell stays the gesture
  /// and hit target; its own ink surfaces are transparent so the highlight
  /// cannot spill over the taller hit band.
  bool _hovered = false;
  bool _pressed = false;

  /// Anchor rect captured when the panel opens, in overlay coordinates. The
  /// overlay gives us tight screen-sized constraints, so the panel clamps its
  /// own width/height/dx against these numbers instead of trusting layout.
  Rect? _anchorRect;

  @override
  void initState() {
    super.initState();
    _capsuleFocus.addListener(_handleFocusChange);
  }

  @override
  void dispose() {
    _capsuleFocus
      ..removeListener(_handleFocusChange)
      ..dispose();
    _panelFocus.dispose();
    super.dispose();
  }

  void _handleFocusChange() {
    if (_showFocusRing == _capsuleFocus.hasFocus) return;
    setState(() => _showFocusRing = _capsuleFocus.hasFocus);
  }

  void _toggle() {
    if (_open) {
      _close();
    } else {
      _openPanel();
    }
  }

  void _openPanel() {
    if (_open) return;
    final box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      _anchorRect = box.localToGlobal(Offset.zero) & box.size;
    }
    setState(() => _open = true);
    _portal.show();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _open) _panelFocus.requestFocus();
    });
  }

  void _close({bool restoreFocus = true}) {
    if (!_open) return;
    setState(() => _open = false);
    _portal.hide();
    if (restoreFocus) _capsuleFocus.requestFocus();
  }

  /// Cancelling removes the armed snapshot, so the capsule disappears with the
  /// panel; do not push focus back to a node that is about to be disposed.
  void _cancel() {
    if (!_open) return;
    setState(() => _open = false);
    _portal.hide();
    cancelReplayWithUndo(context, widget.pending);
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _close();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: _buildPanel,
        child: TapRegion(
          groupId: _tapGroup,
          child: Tooltip(
            message: l10n.replayDetailTitle,
            child: Semantics(
              button: true,
              label: _semanticsLabel(context, l10n),
              excludeSemantics: true,
              child: _buildTapTarget(context, l10n),
            ),
          ),
        ),
      ),
    );
  }

  String _semanticsLabel(BuildContext context, AppLocalizations l10n) {
    final pending = widget.pending;
    return '${l10n.replayStatusChip} · ${replayContestLabel(pending)} · '
        '${replayModeLabel(l10n, pending)} · '
        '${replayDifficultyLabel(l10n, pending)}';
  }

  Widget _buildTapTarget(BuildContext context, AppLocalizations l10n) =>
      SizedBox(
        height: 48,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: const Key('replayStatusCapsule'),
            focusNode: _capsuleFocus,
            onTap: _toggle,
            onHover: (value) {
              if (_hovered != value) setState(() => _hovered = value);
            },
            onHighlightChanged: (value) {
              if (_pressed != value) setState(() => _pressed = value);
            },
            borderRadius: BorderRadius.circular(8),
            // The pill paints its own hover/press tint: the InkWell spans the
            // whole 48dp hit band, so its built-in highlight would look like a
            // 48dp rectangle around a 26dp pill.
            hoverColor: Colors.transparent,
            highlightColor: Colors.transparent,
            splashColor: Colors.transparent,
            focusColor: Colors.transparent,
            child: Center(widthFactor: 1, child: _buildPill(context, l10n)),
          ),
        ),
      );

  Widget _buildPill(BuildContext context, AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    final time = widget.showTime
        ? formatReplayArmedTimeOnly(context, widget.pending.armedAtUtc)
        : null;

    return Container(
      key: const Key('replayStatusCapsulePill'),
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: CapsuleMetrics.padH),
      decoration: BoxDecoration(
        color: _pillColor(scheme),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: _showFocusRing ? scheme.primary : Colors.transparent,
          width: 1.5,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.replay_outlined,
            size: CapsuleMetrics.iconSize,
            color: scheme.primary,
          ),
          const SizedBox(width: CapsuleMetrics.iconGap),
          Text(
            l10n.replayStatusChip,
            maxLines: 1,
            style: ReplayStatusCapsule._labelStyle(context),
          ),
          if (time != null) ...[
            const SizedBox(width: CapsuleMetrics.timeGap),
            Text(
              l10n.replayArmedAt(time),
              maxLines: 1,
              style: ReplayStatusCapsule._timeStyle(context),
            ),
          ],
          const SizedBox(width: CapsuleMetrics.chevronGap),
          Icon(
            Icons.keyboard_arrow_down,
            size: CapsuleMetrics.chevronSize,
            color: scheme.primary,
          ),
        ],
      ),
    );
  }

  Color _pillColor(ColorScheme scheme) {
    final baseColor = scheme.surfaceContainerHigh;
    if (_pressed) {
      return Color.alphaBlend(
        scheme.primary.withValues(alpha: 0.16),
        baseColor,
      );
    }
    if (_hovered) {
      return Color.alphaBlend(
        scheme.primary.withValues(alpha: 0.08),
        baseColor,
      );
    }
    return baseColor;
  }

  Widget _buildPanel(BuildContext context) {
    final geometry = _panelGeometry(context);

    // The Overlay lays every entry out with tight screen-sized constraints
    // (`_RenderTheater.performLayout`), so without this Align the follower and
    // every box below it would be stretched to the whole window.
    return Align(
      alignment: Alignment.topLeft,
      child: CompositedTransformFollower(
        link: _link,
        showWhenUnlinked: false,
        targetAnchor: Alignment.bottomRight,
        followerAnchor: Alignment.topRight,
        offset: Offset(geometry.dx, ReplayStatusCapsule.panelGap),
        child: TapRegion(
          groupId: _tapGroup,
          // Do not steal focus back from whatever the operator clicked.
          onTapOutside: (_) => _close(restoreFocus: false),
          child: Focus(
            focusNode: _panelFocus,
            autofocus: true,
            onKeyEvent: _handleKey,
            child: ReplayDetailsPanel(
              replay: (pending: widget.pending, duration: widget.duration),
              bounds: (width: geometry.width, maxHeight: geometry.maxHeight),
              callbacks: (onCancel: _cancel, onClose: _close),
            ),
          ),
        ),
      ),
    );
  }

  /// Clamps the popover to the screen and right-aligns it under the capsule.
  ({double dx, double width, double maxHeight}) _panelGeometry(
    BuildContext context,
  ) {
    final screen = MediaQuery.sizeOf(context);
    final anchor = _anchorRect;
    const margin = 12.0;
    const gap = ReplayStatusCapsule.panelGap;
    final hasScreen = screen.width > 0 && screen.height > 0;

    final panelWidth = hasScreen
        ? math.min<double>(320, screen.width - margin * 2)
        : 320.0;
    // Vertical room below the capsule, always leaving a bottom margin.
    final belowSpace = !hasScreen || anchor == null
        ? 440.0
        : math.max<double>(0, screen.height - anchor.bottom - gap - margin);
    // Right-aligned to the capsule, shifted left just enough to keep the
    // horizontal margin on both sides.
    final dx = !hasScreen || anchor == null
        ? 0.0
        : math.max(
            math.min<double>(0, screen.width - margin - anchor.right),
            margin + panelWidth - anchor.right,
          );
    return (
      dx: dx,
      width: panelWidth,
      maxHeight: math.min<double>(440, belowSpace),
    );
  }
}
