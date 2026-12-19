import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/listening_review/practice_run_filter.dart';

class HistoryFilterBar extends StatelessWidget {
  const new({
    super.key,
    required this.filter,
    required this.months,
    required this.onChanged,
  });

  final PracticeRunFilter filter;
  final List<PracticeRunMonth> months;
  final ValueChanged<PracticeRunFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _monthMenu(l10n),
          _contestMenu(l10n),
          _modeMenu(l10n),
          _difficultyMenu(l10n),
          _MarkedOnlyToggle(filter: filter, onChanged: onChanged),
          if (!filter.isEmpty)
            TextButton(
              onPressed: () => onChanged(PracticeRunFilter.all),
              child: Text(l10n.filterReset),
            ),
        ],
      ),
    );
  }

  Widget _monthMenu(AppLocalizations l10n) => _FilterMenu(
    value: filter.month?.toString() ?? '',
    items: [
      ('', l10n.filterAllMonths),
      for (final month in months) (month.toString(), month.toString()),
    ],
    onChanged: (value) {
      if (value.isEmpty) {
        onChanged(filter.copyWith(clearMonth: true));
        return;
      }
      final selected = months.where((month) => month.toString() == value);
      onChanged(
        selected.isEmpty
            ? filter.copyWith(clearMonth: true)
            : filter.copyWith(month: selected.first),
      );
    },
  );

  Widget _contestMenu(AppLocalizations l10n) => _FilterMenu(
    value: filter.contestId ?? '',
    items: [
      ('', l10n.filterAllContests),
      for (final definition in ContestRegistry.all)
        (definition.id, definition.name),
    ],
    onChanged: (value) => onChanged(
      filter.copyWith(
        criteria: PracticeRunCriteria(
          contestId: value.isEmpty ? null : value,
          modeId: filter.modeId,
          difficultyId: filter.difficultyId,
        ),
      ),
    ),
  );

  Widget _modeMenu(AppLocalizations l10n) => _FilterMenu(
    value: filter.modeId ?? '',
    items: [
      ('', l10n.filterAllModes),
      ('run', l10n.modeRun),
      ('search-and-pounce', l10n.modeSearchAndPounce),
      ('pileup', l10n.modePileup),
    ],
    onChanged: (value) => onChanged(
      filter.copyWith(
        criteria: PracticeRunCriteria(
          contestId: filter.contestId,
          modeId: value.isEmpty ? null : value,
          difficultyId: filter.difficultyId,
        ),
      ),
    ),
  );

  Widget _difficultyMenu(AppLocalizations l10n) => _FilterMenu(
    value: filter.difficultyId ?? '',
    items: [
      ('', l10n.filterAllDifficulties),
      ('beginner', l10n.difficultyBeginner),
      ('standard', l10n.difficultyStandard),
      ('advanced', l10n.difficultyAdvanced),
    ],
    onChanged: (value) => onChanged(
      filter.copyWith(
        criteria: PracticeRunCriteria(
          contestId: filter.contestId,
          modeId: filter.modeId,
          difficultyId: value.isEmpty ? null : value,
        ),
      ),
    ),
  );
}

class _FilterMenu extends StatelessWidget {
  const new({
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String value;
  final List<(String, String)> items;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textStyle = Theme.of(context).textTheme.bodyMedium;
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: items.any((item) => item.$1 == value) ? value : '',
          isDense: true,
          icon: const Icon(Icons.expand_more, size: 18),
          style: textStyle?.copyWith(color: scheme.onSurface) ?? textStyle,
          items: [
            for (final item in items)
              DropdownMenuItem<String>(
                value: item.$1,
                child: Text(item.$2, maxLines: 1),
              ),
          ],
          onChanged: (next) {
            if (next != null) onChanged(next);
          },
        ),
      ),
    );
  }
}

class _MarkedOnlyToggle extends StatelessWidget {
  const new({required this.filter, required this.onChanged});

  final PracticeRunFilter filter;
  final ValueChanged<PracticeRunFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => onChanged(filter.copyWith(markedOnly: !filter.markedOnly)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: Checkbox(
                value: filter.markedOnly,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onChanged: (value) =>
                    onChanged(filter.copyWith(markedOnly: value ?? false)),
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.star_rounded, size: 17, color: scheme.tertiary),
            const SizedBox(width: 4),
            Text(
              l10n.filterMarkedOnly,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
