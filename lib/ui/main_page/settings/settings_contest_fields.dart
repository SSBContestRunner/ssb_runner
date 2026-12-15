import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_controls.dart';
import 'package:ssb_runner/ui/main_settings/contest_rules_dialog.dart';

/// Contest picker plus the read-only exchange line that it implies.
class SettingsContestFields extends ConsumerWidget {
  const new({super.key, required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final contest = ref.watch(effectiveContestProvider);
    final scheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        settingsMenu<String>(
          spec: (
            enabled: enabled,
            label: l10n.contestNameLabel,
            value: contest.id,
            options: ContestRegistry.all
                .map(
                  (it) => SettingsSelectOption<String>(
                    value: it.id,
                    label: it.name,
                  ),
                )
                .toList(),
            onSelected: (id) {
              if (id != null) {
                ref.read(settingsStateProvider.notifier).contestId = id;
              }
            },
          ),
        ),
        Semantics(
          label: l10n.contestExchangeFieldLabel,
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: l10n.contestExchangeFieldLabel,
              enabled: enabled,
            ),
            child: Text(
              l10n.contestExchangeLabel(contest.id, contest.exchangeLabel),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: enabled
                    ? scheme.onSurface
                    : scheme.onSurface.withValues(alpha: 0.38),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Read-only first line of the contest rules; tapping opens the full dialog.
class SettingsContestRulesRow extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final contest = ref.watch(effectiveContestProvider);
    final firstLine = l10n
        .contestRulesSummary(contest.id, contest.rulesSummary)
        .split('\n')
        .first;

    return SettingsListRow(
      content: (
        icon: Icons.flag_outlined,
        title: l10n.contestRulesTooltip,
        subtitle: firstLine,
      ),
      onTap: () => showDialog<void>(
        context: context,
        builder: (_) => ContestRulesDialog(contest: contest),
      ),
    );
  }
}
