import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/difficulty/difficulty_config.dart';
import 'package:ssb_runner/training/training_profile.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_difficulty_strings.dart';

/// Informational / readonly note shown above the environment selector.
class DifficultyNote extends StatelessWidget {
  const new({super.key, required this.text, this.title});

  final String text;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title case final title?)
                  Text(
                    title,
                    style: Theme.of(context).textTheme.labelMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                Text(text, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

typedef DifficultyCardData = ({
  bool expanded,
  String label,
  VoidCallback onToggle,
  Widget summary,
  Widget editor,
});

/// Collapsible card holding the summary or the expanded parameter editor.
class DifficultyParametersCard extends StatelessWidget {
  const new({super.key, required this.data});

  final DifficultyCardData data;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: data.onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Icon(Icons.tune, size: 20, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      data.label,
                      style: Theme.of(context).textTheme.labelLarge
                          ?.copyWith(color: scheme.primary),
                    ),
                  ),
                  Icon(
                    data.expanded ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                    color: scheme.primary,
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: data.expanded ? data.editor : data.summary,
          ),
        ],
      ),
    );
  }
}

/// Collapsed summary of the current environment.
class DifficultySummary extends StatelessWidget {
  const new({super.key, required this.config, required this.mode});

  final DifficultyConfig config;
  final TrainingMode mode;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final hasNoise = difficultyHasBaseNoise(config);
    final gap = config.pileup.layout.overlap;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            _Metric(
              label: l10n.difficultySpeedLabel,
              value: difficultySpeedText(config.incoming.voice.speedPercent),
            ),
            _Metric(
              label: l10n.difficultySnrLabel,
              value: hasNoise
                  ? difficultyDbText(config.incoming.noise.targetSnrDb)
                  : l10n.difficultyToggleOff,
            ),
            _Metric(
              label: l10n.difficultyHintsShort,
              value: difficultyToggleText(
                l10n,
                value: config.incoming.stageHints,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          difficultyInterferenceSummary(l10n, config),
          style: theme.textTheme.bodySmall,
        ),
        if (mode == TrainingMode.pileup) ...[
          const SizedBox(height: 4),
          Text(
            '${l10n.difficultyItemStations} '
            '${config.pileup.layout.stations} · ${l10n.difficultyGapMs} '
            '${gap.minGapMs}–${gap.maxGapMs} ms',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}

class _Metric extends StatelessWidget {
  const new({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          value,
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}
