import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/constants.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_arming.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_controls.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_dialogs.dart';
import 'package:toastification/toastification.dart';

/// Second settings page: training mode, duration, difficulty and seeds.
class SettingsTrainingPanel extends ConsumerWidget {
  const new({super.key, required this.focusedIssue});

  final SettingsIssue? focusedIssue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final snapshot = ref.watch(settingsStateProvider);
    final options = ref.watch(trainingOptionsProvider);
    final activeChallenge = activeChallengeInfo(ref);
    final enabled = !isSettingsLockedByRun(ref);
    final snapshotLocked =
        snapshot.pendingReplay != null || snapshot.pendingChallenge != null;
    final modeEnabled = enabled && !snapshotLocked;
    final scheme = Theme.of(context).colorScheme;
    final durationIssue =
        focusedIssue?.focusKey == SettingsFocusKeys.trainingDuration
        ? focusedIssue
        : null;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...trainingArmedBanners(
            pendingReplay: snapshot.pendingReplay,
            pendingChallenge: snapshot.pendingChallenge,
            activeChallenge: activeChallenge,
          ),
          SettingsSectionTitle(text: l10n.trainingModeFieldLabel),
          const SizedBox(height: 10),
          _TrainingModeSelector(enabled: modeEnabled, selected: options.mode),
          const SizedBox(height: 8),
          Text(
            l10n.trainingModeDescription(options.mode),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          _DurationDifficultyFields(
            enabled: modeEnabled,
            durationIssue: durationIssue,
          ),
          const SizedBox(height: 16),
          SettingsPracticeSeedRow(enabled: modeEnabled),
        ],
      ),
    );
  }
}

/// Segmented run / S&P / pile-up selector.
class _TrainingModeSelector extends ConsumerWidget {
  const new({required this.enabled, required this.selected});

  final bool enabled;
  final TrainingMode selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return SegmentedButton<TrainingMode>(
      showSelectedIcon: false,
      segments: [
        for (final mode in TrainingMode.values)
          ButtonSegment(value: mode, label: Text(l10n.trainingModeLabel(mode))),
      ],
      selected: {selected},
      onSelectionChanged: enabled
          ? (selection) => ref
                .read(settingsStateProvider.notifier)
                .setMode(selection.first)
          : null,
      style: SegmentedButton.styleFrom(
        backgroundColor: scheme.surfaceContainer,
        foregroundColor: scheme.onSurfaceVariant,
        selectedBackgroundColor: scheme.primaryContainer,
        selectedForegroundColor: scheme.onPrimaryContainer,
        side: BorderSide(color: scheme.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: Theme.of(context).textTheme.labelMedium,
      ),
    );
  }
}

/// Duration input plus the difficulty dropdown.
class _DurationDifficultyFields extends ConsumerStatefulWidget {
  const new({required this.enabled, required this.durationIssue});

  final bool enabled;
  final SettingsIssue? durationIssue;

  @override
  ConsumerState<_DurationDifficultyFields> createState() =>
      _DurationDifficultyFieldsState();
}

class _DurationDifficultyFieldsState
    extends ConsumerState<_DurationDifficultyFields> {
  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: ref.read(trainingOptionsProvider).duration.toString(),
    );
    _focusNode.addListener(_restoreOnBlur);
  }

  /// An empty box stays empty while it has focus; only fall back to the stored
  /// value once focus leaves, so the field never displays a blank duration.
  void _restoreOnBlur() {
    if (_focusNode.hasFocus || !mounted) {
      return;
    }
    if (_controller.text.isEmpty) {
      final duration = ref.read(trainingOptionsProvider).duration;
      _controller.text = duration.toString();
    }
  }

  void _onChanged(String input) {
    final parsed = int.tryParse(input);
    final result = ref
        .read(settingsStateProvider.notifier)
        .setDuration(parsed ?? 0);

    // Show the clamped value immediately, e.g. typing 999 becomes 120.
    if (result.clamped) {
      final text = result.value.toString();
      _controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      final l10n = AppLocalizations.of(context);
      toastification.show(
        title: Text(l10n.maxDurationWarning(maxDurationInMinutesPerRun)),
        autoCloseDuration: const Duration(seconds: 2),
        type: ToastificationType.warning,
        style: ToastificationStyle.fillColored,
      );
    }
  }

  @override
  void dispose() {
    _focusNode
      ..removeListener(_restoreOnBlur)
      ..dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final options = ref.watch(trainingOptionsProvider);
    final issue = widget.durationIssue;

    // Keep the field in step with an external change (replay armed, run start)
    // without fighting the operator while they are typing.
    ref.listen(trainingOptionsProvider.select((value) => value.duration), (
      previous,
      next,
    ) {
      if (_focusNode.hasFocus || _controller.text == next.toString()) {
        return;
      }
      final text = next.toString();
      _controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    });

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: SettingsFieldAnchor(
            focusKey: SettingsFocusKeys.trainingDuration,
            child: Semantics(
              label: l10n.practiceDurationSemantics,
              child: TextFormField(
                enabled: widget.enabled,
                autofocus: issue != null,
                controller: _controller,
                focusNode: _focusNode,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                keyboardType: TextInputType.number,
                onChanged: _onChanged,
                decoration: InputDecoration(
                  labelText: l10n.durationLabel,
                  suffixText: l10n.durationUnit,
                  errorText: issue == null
                      ? null
                      : l10n.settingsIssueMessage(issue),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: settingsMenu<TrainingDifficulty>(
            spec: (
              enabled: widget.enabled,
              label: l10n.difficultyFieldLabel,
              value: options.difficulty,
              options: TrainingDifficulty.values
                  .map(
                    (it) => SettingsSelectOption(
                      value: it,
                      label: l10n.trainingDifficultyLabel(it),
                    ),
                  )
                  .toList(),
              onSelected: (value) =>
                  ref.read(settingsStateProvider.notifier).setDifficulty(value),
            ),
          ),
        ),
      ],
    );
  }
}
