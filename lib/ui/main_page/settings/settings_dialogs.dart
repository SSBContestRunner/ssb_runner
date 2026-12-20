import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/listening_review/practice_run_settings_history_providers.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_controls.dart';
import 'package:ssb_runner/ui/share/share_session_dialog.dart';

/// Row that opens the practice-seed dialog.
class SettingsPracticeSeedRow extends ConsumerWidget {
  const new({super.key, required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final appSettings = ref.watch(appSettingsProvider);

    return SettingsListRow(
      content: (
        icon: Icons.casino_outlined,
        title: l10n.practiceSeed,
        subtitle: appSettings.practiceSeedSummary.isEmpty
            ? l10n.practiceSeed
            : l10n.practiceSeedWithSummary(appSettings.practiceSeedSummary),
      ),
      onTap: enabled
          ? () => showDialog<void>(
              context: context,
              builder: (_) => _PracticeSeedDialog(settings: appSettings),
            )
          : null,
    );
  }
}

/// Practice-seed dialog: fixed seeds for reproducible sessions.
class _PracticeSeedDialog extends StatefulWidget {
  const new({required this.settings});

  final AppSettings settings;

  @override
  State<_PracticeSeedDialog> createState() => _PracticeSeedDialogState();
}

class _PracticeSeedDialogState extends State<_PracticeSeedDialog> {
  late final TextEditingController _questionController;
  late final TextEditingController _audioController;
  late bool _lockQuestion;
  late bool _lockAudio;

  @override
  void initState() {
    super.initState();
    _questionController = TextEditingController(
      text: widget.settings.questionSeed?.toString() ?? '',
    );
    _audioController = TextEditingController(
      text: widget.settings.audioSeed?.toString() ?? '',
    );
    _lockQuestion = widget.settings.lockQuestionSeed;
    _lockAudio = widget.settings.lockAudioSeed;
  }

  @override
  void dispose() {
    _questionController.dispose();
    _audioController.dispose();
    super.dispose();
  }

  Future<void> _copyQuestionSeed() async {
    final value = _questionController.text.trim();
    if (value.isEmpty) {
      return;
    }
    await Clipboard.setData(ClipboardData(text: value));
  }

  void _save() {
    final question = int.tryParse(_questionController.text.trim());
    final audio = int.tryParse(_audioController.text.trim());
    widget.settings
      ..lockQuestionSeed = _lockQuestion
      ..lockAudioSeed = _lockAudio
      ..questionSeed = question
      ..audioSeed = audio
      ..pendingQuestionSeed = question
      ..pendingAudioSeed = audio;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return AlertDialog(
      title: Text(l10n.practiceSeed),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SeedField(
                controller: _questionController,
                label: l10n.questionSeedLabel,
                helper: l10n.questionSeedHelper,
              ),
              _LockSwitch(
                title: l10n.lockQuestionSeed,
                subtitle: l10n.lockQuestionSeedSubtitle,
                value: _lockQuestion,
                onChanged: (value) => setState(() => _lockQuestion = value),
              ),
              const SizedBox(height: 12),
              _SeedField(
                controller: _audioController,
                label: l10n.audioSeedLabel,
                helper: l10n.audioSeedHelper,
              ),
              _LockSwitch(
                title: l10n.lockAudioSeed,
                subtitle: l10n.lockAudioSeedSubtitle,
                value: _lockAudio,
                onChanged: (value) => setState(() => _lockAudio = value),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _copyQuestionSeed,
          child: Text(l10n.copyQuestionSeed),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(onPressed: _save, child: Text(l10n.save)),
      ],
    );
  }
}

class _SeedField extends StatelessWidget {
  const new({
    required this.controller,
    required this.label,
    required this.helper,
  });

  final TextEditingController controller;
  final String label;
  final String helper;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      child: TextField(
        controller: controller,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(labelText: label, helperText: helper),
      ),
    );
  }
}

class _LockSwitch extends StatelessWidget {
  const new({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text(subtitle),
      value: value,
      onChanged: onChanged,
    );
  }
}

/// Completed sessions; tapping one arms its seeds as a replay.
class SettingsSessionHistoryDialog extends ConsumerWidget {
  const new({super.key, required this.settings});

  final AppSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final history = ref.watch(practiceRunSettingsHistoryProvider);
    final fallback = <SettingsHistoryItem>[
      for (final review in settings.sessionHistory)
        (entry: null, review: review),
    ];

    return AlertDialog(
      title: Text(l10n.pastSessionsTitle),
      content: SizedBox(
        width: 440,
        child: history.when(
          loading: () => _buildList(context, fallback, l10n),
          error: (error, stack) => _buildList(context, fallback, l10n),
          data: (items) => _buildList(context, items, l10n),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.close),
        ),
      ],
    );
  }

  Widget _buildList(
    BuildContext context,
    List<SettingsHistoryItem> items,
    AppLocalizations l10n,
  ) {
    if (items.isEmpty) return Text(l10n.noCompletedSessions);
    // Keep the tiles' hover/ink feedback inside the scroll viewport;
    // otherwise it is painted on the dialog's Material and leaks under
    // the actions row when the last tile is partially scrolled out.
    return Material(
      type: MaterialType.transparency,
      child: ListView.separated(
        shrinkWrap: true,
        itemCount: items.length,
        separatorBuilder: (_, _) => const Divider(),
        itemBuilder: (_, index) => _SessionTile(
          review: items[index].review,
          index: index,
          settings: settings,
        ),
      ),
    );
  }
}

class _SessionTile extends StatelessWidget {
  const new({
    required this.review,
    required this.index,
    required this.settings,
  });

  final TrainingRunReview review;
  final int index;
  final AppSettings settings;

  void _armReplay(BuildContext context, AppLocalizations l10n) {
    final messenger = ScaffoldMessenger.of(context);
    // Arming replaces the snapshot only; ordinary settings stay exactly as
    // they were until a run really starts.
    settings.armReplay(PendingReplay.fromReview(review));
    Navigator.pop(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text(l10n.replaySeedSnack(review.metadata.questionSeed)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final accuracy = (review.accuracy * 100).toStringAsFixed(1);
    final running = settings.contestRunningCheck?.call() ?? false;

    return Semantics(
      label: l10n.sessionHistorySemantics(
        review.metadata.contestName,
        accuracy,
      ),
      child: ListTile(
        enabled: !running,
        onTap: () => _armReplay(context, l10n),
        title: Text(
          '${review.metadata.contestName} · '
          '${l10n.trainingModeLabelById(review.metadata.modeId)}',
        ),
        subtitle: Text(
          l10n.sessionHistorySubtitle(
            review.qsoCount,
            accuracy,
            review.qsosPerHour.toStringAsFixed(1),
            review.metadata.questionSeed,
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.sessionHistoryScore(review.score)),
            const SizedBox(width: 4),
            IconButton(
              key: Key('historyShareButton_$index'),
              icon: const Icon(Icons.share_outlined, size: 18),
              tooltip: review.qsoCount == 0
                  ? l10n.shareQsoRequired
                  : l10n.shareScore,
              onPressed: review.qsoCount == 0
                  ? null
                  : () => showShareSessionDialog(
                      context,
                      review: review,
                      settings: settings,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
