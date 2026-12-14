import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_controls.dart';
import 'package:ssb_runner/ui/main_settings/contest_rules_dialog.dart';

/// Contest picker plus the read-only exchange line that it implies.
class SettingsContestFields extends ConsumerStatefulWidget {
  const new({super.key, required this.enabled});

  final bool enabled;

  @override
  ConsumerState<SettingsContestFields> createState() =>
      _SettingsContestFieldsState();
}

class _SettingsContestFieldsState extends ConsumerState<SettingsContestFields> {
  final _contestNameController = TextEditingController();
  final _contestExchangeController = TextEditingController();

  ContestDefinition? _syncedContest;
  AppLocalizations? _syncedL10n;

  void _syncControllers(ContestDefinition contest, AppLocalizations l10n) {
    if (identical(contest, _syncedContest) && identical(l10n, _syncedL10n)) {
      return;
    }
    _syncedContest = contest;
    _syncedL10n = l10n;
    _contestNameController.text = contest.name;
    _contestExchangeController.text = l10n.contestExchangeLabel(
      contest.id,
      contest.exchangeLabel,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final contest = ref.watch(effectiveContestProvider);
    _syncControllers(contest, l10n);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        DropdownMenu<String>(
          enabled: widget.enabled,
          controller: _contestNameController,
          expandedInsets: EdgeInsets.zero,
          onSelected: (id) {
            if (id != null) {
              ref.read(settingsStateProvider.notifier).contestId = id;
            }
          },
          dropdownMenuEntries: ContestRegistry.all
              .map(
                (contest) =>
                    DropdownMenuEntry(value: contest.id, label: contest.name),
              )
              .toList(),
          label: Text(l10n.contestNameLabel),
        ),
        TextField(
          enabled: widget.enabled,
          readOnly: true,
          maxLines: null,
          controller: _contestExchangeController,
          decoration: InputDecoration(
            labelText: l10n.contestExchangeFieldLabel,
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _contestExchangeController.dispose();
    _contestNameController.dispose();
    super.dispose();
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
