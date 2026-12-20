part of 'detail_qso_table.dart';

class _DetailTableHeader extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.labelMedium
        ?.copyWith(color: scheme.onSurfaceVariant, letterSpacing: 0.3);
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border(
          top: BorderSide(color: scheme.outlineVariant),
          bottom: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      child: Row(
        children: [
          SizedBox(width: 40, child: Text(l10n.detailColumnMark, style: style)),
          SizedBox(width: 72, child: Text(l10n.detailColumnUtc, style: style)),
          Expanded(
            flex: 16,
            child: Text(l10n.detailColumnHeardCall, style: style),
          ),
          Expanded(
            flex: 16,
            child: Text(l10n.detailColumnCorrectCall, style: style),
          ),
          Expanded(
            flex: 15,
            child: Text(l10n.detailColumnExchange, style: style),
          ),
          SizedBox(
            width: 112,
            child: Text(l10n.detailColumnResult, style: style),
          ),
          SizedBox(
            width: 54,
            child: Text(
              l10n.detailColumnReplay,
              textAlign: TextAlign.center,
              style: style,
            ),
          ),
        ],
      ),
    );
  }
}
