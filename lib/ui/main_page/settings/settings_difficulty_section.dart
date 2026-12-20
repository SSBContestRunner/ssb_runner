import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/training/difficulty/difficulty_planning.dart';
import 'package:ssb_runner/training/difficulty/difficulty_record.dart';
import 'package:ssb_runner/training/difficulty/difficulty_types.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_arming.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_ui.dart';
import 'package:toastification/toastification.dart';

typedef _HeaderSpec = ({
  String chosen,
  bool isCustom,
  String source,
  bool locked,
  bool draftActive,
});

typedef _EnvironmentView = ({
  DifficultySelection selection,
  DifficultyConfig base,
  DifficultyConfig current,
  bool isCustom,
  String source,
  bool locked,
  bool runLocked,
  DifficultyRecordIssue recordIssue,
});

typedef _ChooseRequest = ({
  String id,
  DifficultySelection selection,
  DifficultyConfig current,
  bool draftActive,
});

typedef _HeaderData = ({
  AppLocalizations l10n,
  _HeaderSpec spec,
  DifficultySelection selection,
  DifficultyConfig current,
  ValueChanged<String>? onChoose,
});

/// Training environment selector, summary card and expandable parameter
/// editor, following the difficulty profile prototype.
class DifficultyEnvironmentSection extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<DifficultyEnvironmentSection> createState() =>
      _DifficultyEnvironmentSectionState();
}

class _DifficultyEnvironmentSectionState
    extends ConsumerState<DifficultyEnvironmentSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final snapshot = ref.watch(settingsStateProvider);
    final options = ref.watch(trainingOptionsProvider);
    final draft = ref.watch(difficultyDraftProvider);
    final view = _buildView(snapshot, options, draft);
    final header = _headerData(l10n, view, draft);
    final DifficultyCardData card = (
      expanded: _expanded,
      label: _expanded
          ? l10n.difficultyHide
          : (view.locked ? l10n.difficultyView : l10n.difficultyAdjust),
      onToggle: () => setState(() => _expanded = !_expanded),
      summary: DifficultySummary(config: view.current, mode: options.mode),
      editor: DifficultyEditor(
        data: DifficultyOptionContext(
          config: view.current,
          base: view.base,
          locked: view.locked,
          isDraft: draft != null && !view.locked,
        ),
        mode: options.mode,
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (view.recordIssue != DifficultyRecordIssue.none)
          DifficultyNote(text: l10n.difficultyBadData),
        if (view.runLocked)
          DifficultyNote(
            title: l10n.difficultyReadonlyTitle,
            text: l10n.difficultyFrozen,
          ),
        const SizedBox(height: 4),
        _DifficultyHeader(data: header),
        const SizedBox(height: 10),
        DifficultyParametersCard(data: card),
      ],
    );
  }

  _EnvironmentView _buildView(
    SettingsSnapshot snapshot,
    TrainingOptions options,
    DifficultyConfig? draft,
  ) {
    final runLocked = isSettingsLockedByRun(ref);
    final locked = runLocked || _snapshotLocked(snapshot);
    final selection = snapshot.difficultySelection;
    final resolved = options.resolvedDifficulty;
    final base = locked ? resolved.config : selection.activeConfig;
    final current = locked ? resolved.config : (draft ?? base);
    final isCustom = locked
        ? resolved.identity.isCustom
        : <bool>[draft != null, selection.isCustom].any((value) => value);
    final source = locked
        ? resolved.identity.sourcePresetId
        : current.sourcePresetId;
    return (
      selection: selection,
      base: base,
      current: current,
      isCustom: isCustom,
      source: source,
      locked: locked,
      runLocked: runLocked,
      recordIssue: snapshot.difficultyRecordIssue,
    );
  }

  bool _snapshotLocked(SettingsSnapshot snapshot) {
    final byPlan =
        snapshot.plannedDifficulty.source != DifficultyPlanSource.settings;
    return <bool>[
      snapshot.pendingReplay != null,
      snapshot.pendingChallenge != null,
      byPlan,
    ].any((value) => value);
  }

  _HeaderData _headerData(
    AppLocalizations l10n,
    _EnvironmentView view,
    DifficultyConfig? draft,
  ) {
    final spec = (
      chosen: view.isCustom
          ? DifficultyPresetRegistry.customId
          : view.selection.presetId,
      isCustom: view.isCustom,
      source: view.source,
      locked: view.locked,
      draftActive: draft != null,
    );
    return (
      l10n: l10n,
      spec: spec,
      selection: view.selection,
      current: view.current,
      onChoose: view.locked
          ? null
          : (id) => _choose((
              id: id,
              selection: view.selection,
              current: view.current,
              draftActive: draft != null,
            )),
    );
  }

  Future<void> _choose(_ChooseRequest req) async {
    final l10n = AppLocalizations.of(context);
    final mode = ref.read(trainingOptionsProvider).mode;
    final next = _selectionFor(req.id, req.selection);
    final confirmed = await _confirmIfNeeded(l10n, req, next, mode);
    if (!confirmed || !mounted) return;
    final saved = await ref
        .read(settingsStateProvider.notifier)
        .saveDifficultySelection(next);
    if (!mounted) return;
    if (!saved) {
      _showSaveError(l10n);
      return;
    }
    ref.read(difficultyDraftProvider.notifier).clear();
    if (req.id == DifficultyPresetRegistry.customId) {
      setState(() => _expanded = true);
    }
  }

  Future<bool> _confirmIfNeeded(
    AppLocalizations l10n,
    _ChooseRequest req,
    DifficultySelection next,
    TrainingMode mode,
  ) async {
    final countChanged =
        mode == TrainingMode.pileup &&
        next.activeConfig.pileup.layout.stations !=
            req.current.pileup.layout.stations;
    if (!req.draftActive && !countChanged) return true;
    final detail = _confirmationDetail(
      l10n,
      draftActive: req.draftActive,
      countChanged: countChanged,
    );
    final confirmed = await showDifficultyConfirm(
      context,
      title: req.draftActive
          ? l10n.difficultyDirty
          : l10n.difficultyItemStations,
      message: detail,
      accept: req.draftActive
          ? l10n.difficultyDiscard
          : l10n.difficultyContinue,
    );
    return confirmed;
  }

  String _confirmationDetail(
    AppLocalizations l10n, {
    required bool draftActive,
    required bool countChanged,
  }) => [
    if (draftActive) l10n.difficultyDiscardHelp,
    if (countChanged) l10n.difficultyWarningStationCount,
  ].join(' ');

  void _showSaveError(AppLocalizations l10n) {
    toastification.show(
      title: Text(l10n.difficultySaveError),
      autoCloseDuration: const Duration(seconds: 2),
      type: ToastificationType.warning,
      style: ToastificationStyle.fillColored,
    );
  }

  DifficultySelection _selectionFor(String id, DifficultySelection selection) {
    if (id != DifficultyPresetRegistry.customId) {
      return selection.selectPreset(id);
    }
    return DifficultySelection.custom(selection.slot ?? selection.activeConfig);
  }
}

class _DifficultyHeader extends StatelessWidget {
  const new({required this.data});

  final _HeaderData data;

  @override
  Widget build(BuildContext context) {
    final l10n = data.l10n;
    final spec = data.spec;
    final ids = [
      for (final preset in TrainingDifficulty.values) preset.id,
      DifficultyPresetRegistry.customId,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.difficultyEnvironmentLabel,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            if (spec.isCustom)
              Text(
                l10n.difficultyFromSource(
                  l10n.trainingDifficultyLabelById(spec.source),
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
        const SizedBox(height: 8),
        DifficultySegmented<String>(
          options: [
            for (final id in ids)
              (value: id, label: l10n.trainingDifficultyLabelById(id)),
          ],
          selected: spec.chosen,
          onChanged: data.onChoose,
        ),
      ],
    );
  }
}
