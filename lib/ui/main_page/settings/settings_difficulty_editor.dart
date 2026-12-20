import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/settings/difficulty_draft.dart';
import 'package:ssb_runner/state/settings/settings_state_providers.dart';
import 'package:ssb_runner/training/difficulty/difficulty_edit.dart';
import 'package:ssb_runner/training/difficulty/difficulty_effect_edit.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_controls.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_dialog.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_effect_controls.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_option_row.dart';

/// Expanded parameter editor of the training environment card.
class DifficultyEditor extends ConsumerWidget {
  const new({super.key, required this.data, required this.mode});

  final DifficultyOptionContext data;
  final TrainingMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final notifier = ref.read(difficultyDraftProvider.notifier);
    final hasDraft = ref.watch(difficultyDraftProvider) != null;
    final savedCustom = ref
        .watch(settingsStateProvider)
        .difficultySelection
        .isCustom;
    final actions = DifficultyOptionActions(
      onEdit: (change) => notifier.edit(base: data.base, change: change),
      onCount: (count) => _changeCount(context, ref, count),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!data.locked)
          _EditorToolbar(
            isCustom: hasDraft || savedCustom,
            onReset: () => _reset(context, ref),
            onClear: () =>
                notifier.edit(base: data.base, change: clearInterference),
          ),
        ..._groups(context, l10n, actions),
      ],
    );
  }

  List<Widget> _groups(
    BuildContext context,
    AppLocalizations l10n,
    DifficultyOptionActions actions,
  ) => [
    ..._voiceGroups(l10n, actions),
    ..._interferenceGroups(l10n, actions),
    if (mode == TrainingMode.pileup) ..._pileupGroups(l10n, actions),
    _group(l10n.difficultyGroupAssist, [
      _option(DifficultyOptionKind.hints, actions),
    ]),
  ];

  List<Widget> _voiceGroups(
    AppLocalizations l10n,
    DifficultyOptionActions actions,
  ) => [
    _group(l10n.difficultyGroupVoice, [
      _option(DifficultyOptionKind.speed, actions),
    ]),
    _group(l10n.difficultyGroupNoise, [
      _option(DifficultyOptionKind.hiss, actions),
      _option(DifficultyOptionKind.clip, actions),
      _option(DifficultyOptionKind.snr, actions),
    ]),
    _group(l10n.difficultyGroupSignal, [
      _effect(DifficultyEffectId.qsb, l10n.difficultyItemQsb, actions),
      _effect(DifficultyEffectId.offset, l10n.difficultyItemOffset, actions),
      _effect(
        DifficultyEffectId.variation,
        l10n.difficultyItemVariation,
        actions,
      ),
    ]),
    _group(l10n.difficultyGroupAdvancedVoice, [
      _option(DifficultyOptionKind.compression, actions),
    ], note: l10n.difficultyNoteSingle),
  ];

  List<Widget> _interferenceGroups(
    AppLocalizations l10n,
    DifficultyOptionActions actions,
  ) => [
    _group(l10n.difficultyGroupAmbient, [
      _effect(DifficultyEffectId.qrn, l10n.difficultyItemQrn, actions),
    ]),
    _group(l10n.difficultyGroupQrm, [
      _effect(DifficultyEffectId.whistle, l10n.difficultyItemWhistle, actions),
      _effect(DifficultyEffectId.cw, l10n.difficultyItemCw, actions),
      _effect(DifficultyEffectId.rtty, l10n.difficultyItemRtty, actions),
      _effect(DifficultyEffectId.speech, l10n.difficultyItemSpeech, actions),
      _effect(
        DifficultyEffectId.adjacent,
        l10n.difficultyItemAdjacent,
        actions,
      ),
      _effect(
        DifficultyEffectId.leak,
        l10n.difficultyItemLeak,
        actions,
        child: true,
      ),
      _effect(
        DifficultyEffectId.splatter,
        l10n.difficultyItemSplatter,
        actions,
        child: true,
      ),
    ]),
  ];

  List<Widget> _pileupGroups(
    AppLocalizations l10n,
    DifficultyOptionActions actions,
  ) => [
    _group(l10n.difficultyGroupPileup, [
      _pileup(DifficultyPileupControl.stations, actions),
      _pileup(DifficultyPileupControl.overlap, actions),
      _option(DifficultyOptionKind.letters, actions),
      _option(DifficultyOptionKind.floor, actions),
    ]),
    _group(l10n.difficultyGroupSeparation, [
      _effect(DifficultyEffectId.volume, l10n.difficultyItemVolume, actions),
      _effect(DifficultyEffectId.pace, l10n.difficultyItemPace, actions),
      _effect(DifficultyEffectId.tone, l10n.difficultyItemTone, actions),
      _effect(DifficultyEffectId.frequency, l10n.difficultyItemFreq, actions),
    ], note: l10n.difficultyNoteSeparation),
  ];

  Widget _option(DifficultyOptionKind kind, DifficultyOptionActions actions) =>
      DifficultyOptionRow(
        spec: DifficultyOptionSpec(kind: kind, context: data, actions: actions),
      );

  Widget _effect(
    DifficultyEffectId id,
    String label,
    DifficultyOptionActions actions, {
    bool child = false,
  }) => DifficultyEffectOptionRow(
    option: DifficultyEffectOption(id: id, label: label, child: child),
    context: data,
    actions: actions,
  );

  Widget _pileup(
    DifficultyPileupControl kind,
    DifficultyOptionActions actions,
  ) => DifficultyPileupOptionRow(kind: kind, context: data, actions: actions);

  Widget _group(String title, List<Widget> children, {String? note}) =>
      _EditorGroup(title: title, note: note, children: children);

  Future<void> _changeCount(
    BuildContext buildContext,
    WidgetRef ref,
    int count,
  ) async {
    if (count == data.config.pileup.layout.stations) return;
    final l10n = AppLocalizations.of(buildContext);
    final ok = await showDifficultyConfirm(
      buildContext,
      title: l10n.difficultyItemStations,
      message: l10n.difficultyWarningStationCount,
      accept: l10n.difficultyContinue,
    );
    if (!ok) return;
    ref
        .read(difficultyDraftProvider.notifier)
        .edit(base: data.base, change: (cfg) => editStations(cfg, count));
  }

  Future<void> _reset(BuildContext buildContext, WidgetRef ref) async {
    final source = resetToSourcePreset(data.config);
    if (mode == TrainingMode.pileup &&
        source.pileup.layout.stations != data.config.pileup.layout.stations) {
      final l10n = AppLocalizations.of(buildContext);
      final ok = await showDifficultyConfirm(
        buildContext,
        title: l10n.difficultyReset,
        message: l10n.difficultyWarningStationCount,
        accept: l10n.difficultyContinue,
      );
      if (!ok) return;
    }
    ref
        .read(difficultyDraftProvider.notifier)
        .edit(base: data.base, change: (_) => source);
  }
}

class _EditorToolbar extends StatelessWidget {
  const new({
    required this.isCustom,
    required this.onReset,
    required this.onClear,
  });

  final bool isCustom;
  final VoidCallback onReset;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          if (!isCustom)
            Text(
              l10n.difficultyDraftNote,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton.icon(
                onPressed: isCustom ? onReset : null,
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(l10n.difficultyReset),
              ),
              TextButton(onPressed: onClear, child: Text(l10n.difficultyClear)),
            ],
          ),
        ],
      ),
    );
  }
}

class _EditorGroup extends StatelessWidget {
  const new({required this.title, required this.children, this.note});

  final String title;
  final List<Widget> children;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: 4),
          ...children,
          if (note case final note?)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(note, style: theme.textTheme.bodySmall),
            ),
        ],
      ),
    );
  }
}
