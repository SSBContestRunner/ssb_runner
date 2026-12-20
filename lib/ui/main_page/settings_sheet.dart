import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/settings/settings_readiness.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_audio_panel.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_contest_panel.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_controls.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_ui.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_system_panel.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_training_panel.dart';

/// Opens the settings drawer on [initialTab] and focuses [focusFieldKey].
Future<void> showSettingsSheet(
  BuildContext context, {
  SettingsTab initialTab = SettingsTab.contestStation,
  String? focusFieldKey,
}) {
  final barrierLabel = MaterialLocalizations.of(context)
      .modalBarrierDismissLabel;

  // No dependency plumbing: the dialog lives in the Navigator overlay, which
  // sits under the root ProviderScope, so every provider is already visible.
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: barrierLabel,
    barrierColor: Theme.of(context).colorScheme.scrim,
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      return SettingsSheet(
        initialTab: initialTab,
        focusFieldKey: focusFieldKey,
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return Align(
        alignment: Alignment.centerRight,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.06, 0),
            end: Offset.zero,
          ).animate(curved),
          child: FadeTransition(opacity: curved, child: child),
        ),
      );
    },
  );
}

class SettingsSheet extends ConsumerStatefulWidget {
  const new({
    super.key,
    this.initialTab = SettingsTab.contestStation,
    this.focusFieldKey,
  });

  /// Tab the drawer opens on. Used by the "cannot start" checklist so the
  /// operator lands on the page that owns the problem.
  final SettingsTab initialTab;

  /// Field to scroll to and focus once the drawer is laid out.
  final String? focusFieldKey;

  @override
  ConsumerState<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends ConsumerState<SettingsSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  /// Stable anchors for the fields that can be the target of a deep link.
  final Map<String, GlobalKey> _fieldKeys = {};

  @override
  void initState() {
    super.initState();
    _tabController =
        TabController(
          length: SettingsTab.values.length,
          initialIndex: widget.initialTab.index,
          vsync: this,
        )..addListener(() {
          if (!_tabController.indexIsChanging) {
            setState(() {});
          }
        });

    WidgetsBinding.instance.addPostFrameCallback((_) => _revealFocusedField());
  }

  GlobalKey _keyFor(String focusKey) =>
      _fieldKeys.putIfAbsent(focusKey, GlobalKey.new);

  void _revealFocusedField() {
    if (!mounted) return;
    final focusKey = widget.focusFieldKey;
    if (focusKey == null) return;
    final target = _fieldKeys[focusKey]?.currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      alignment: 0.12,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  SettingsIssue? _focusedIssue(List<SettingsIssue> issues) {
    final focusKey = widget.focusFieldKey;
    if (focusKey == null) return null;
    for (final issue in issues) {
      if (issue.focusKey == focusKey) return issue;
    }
    return null;
  }

  /// Closes the drawer, guarding an unsaved custom-profile draft first.
  Future<void> _dismiss() async {
    if (ref.read(difficultyDraftProvider) != null) {
      final l10n = AppLocalizations.of(context);
      final ok = await showDifficultyConfirm(
        context,
        title: l10n.difficultyDirty,
        message: l10n.difficultyDiscardHelp,
        accept: l10n.difficultyDiscard,
      );
      if (!ok || !mounted) return;
      ref.read(difficultyDraftProvider.notifier).clear();
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    final issues = ref.watch(settingsReadinessProvider);
    final counts = settingsIssueCountsByTab(issues);
    final focusedIssue = _focusedIssue(issues);
    final hasDraft = ref.watch(difficultyDraftProvider) != null;

    return PopScope(
      canPop: !hasDraft,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_dismiss());
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            Navigator.of(context).maybePop();
          },
        },
        child: FocusScope(
          autofocus: true,
          child: Semantics(
            scopesRoute: true,
            explicitChildNodes: true,
            label: l10n.settingsTitle,
            child: Align(
              alignment: Alignment.centerRight,
              child: Material(
                color: scheme.surfaceContainerLow,
                surfaceTintColor: Colors.transparent,
                elevation: 2,
                shadowColor: scheme.shadow,
                borderRadius: const BorderRadius.horizontal(
                  left: Radius.circular(28),
                ),
                clipBehavior: Clip.antiAlias,
                child: SizedBox(
                  width: min(480, size.width * 0.94),
                  height: size.height,
                  child: Column(
                    children: [
                      _SheetHeader(onClose: _dismiss),
                      TabBar(
                        controller: _tabController,
                        tabs: [
                          for (final tab in SettingsTab.values)
                            _SettingsTab(
                              label: l10n.settingsTabLabel(tab),
                              issueCount: counts[tab] ?? 0,
                            ),
                        ],
                      ),
                      Expanded(
                        child: SettingsFocusRegistry(
                          keyFor: _keyFor,
                          child: IndexedStack(
                            index: _tabController.index,
                            children: [
                              SettingsContestStationPanel(
                                focusedIssue: focusedIssue,
                              ),
                              SettingsTrainingPanel(focusedIssue: focusedIssue),
                              const SettingsAudioPanel(),
                              const SettingsSystemPanel(),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A tab label that shows a dot when the page still has issues.
class _SettingsTab extends StatelessWidget {
  const new({required this.label, required this.issueCount});

  final String label;
  final int issueCount;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Tab(
      child: Semantics(
        excludeSemantics: true,
        label: issueCount == 0
            ? label
            : AppLocalizations.of(context).readinessTabBadge(label, issueCount),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(label, softWrap: false, overflow: TextOverflow.fade),
            ),
            if (issueCount > 0) ...[
              const SizedBox(width: 6),
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SheetHeader extends StatelessWidget {
  const new({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 22, 16, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'SSB RUNNER',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    letterSpacing: 1.2,
                  ),
                ),
                Text(
                  l10n.settingsTitle,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: l10n.close,
            onPressed: onClose,
            icon: const Icon(Icons.close),
          ),
        ],
      ),
    );
  }
}
