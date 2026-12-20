import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/constants.dart';
import 'package:ssb_runner/common/upper_case_formatter.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/listening_review/qso_result.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

class BlindReviewHeader extends StatelessWidget {
  const new({super.key, required this.progress, required this.onExit});

  final String progress;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        children: [
          OutlinedButton.icon(
            key: const Key('blindExitButton'),
            onPressed: onExit,
            icon: const Icon(Icons.chevron_left_rounded, size: 18),
            label: Text(l10n.blindExit),
            style: OutlinedButton.styleFrom(
              foregroundColor: scheme.primary,
              side: BorderSide(color: scheme.outlineVariant),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              l10n.blindReviewTitle,
              style: Theme.of(context).textTheme.headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          if (progress.isNotEmpty)
            Text(
              progress,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}

class BlindTemporaryInput extends StatelessWidget {
  const new({super.key, required this.controller, required this.focusNode});

  final TextEditingController controller;
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('blindInputField'),
          controller: controller,
          focusNode: focusNode,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.characters,
          inputFormatters: [
            UpperCaseTextFormatter(),
            LengthLimitingTextInputFormatter(maxCallsignLength),
            FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9/]')),
          ],
          style: AppDataText.style(context, fontSize: 20),
          decoration: InputDecoration(
            labelText: l10n.blindInputLabel,
            helperText: l10n.blindInputHint,
            helperMaxLines: 2,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          l10n.blindTemporaryNote,
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class BlindAnswerView extends StatelessWidget {
  const new({super.key, required this.row});

  final QsoResult row;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final callWrong = !row.call.isCorrect;
    final exchangeWrong = !row.exchange.isCorrect;
    final parts = <String>[
      if (callWrong) l10n.blindCallError,
      if (exchangeWrong) l10n.blindExchangeError,
    ];
    final result = parts.isEmpty ? l10n.blindResultCorrect : parts.join(' · ');
    return Container(
      key: const Key('blindAnswerView'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.blindCorrectCallLabel,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
          Text(
            row.correctCall,
            style: AppDataText.style(
              context,
              fontSize: 22,
              color: scheme.onSurface,
              metrics: const AppDataTextMetrics(fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: 10),
          _AnswerLine(
            label: l10n.blindOriginalCopyLabel,
            value: '${row.call.data} · ${row.exchange.data}',
          ),
          const SizedBox(height: 6),
          _AnswerLine(
            label: l10n.blindOriginalResultLabel,
            value: result,
            highlight: callWrong || exchangeWrong,
          ),
        ],
      ),
    );
  }
}

class _AnswerLine extends StatelessWidget {
  const new({required this.label, required this.value, this.highlight = false});

  final String label;
  final String value;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        SizedBox(
          width: 96,
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
        Expanded(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppDataText.style(
              context,
              fontSize: 15,
              color: highlight ? scheme.error : scheme.onSurface,
              metrics: const AppDataTextMetrics(fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }
}

class BlindCompletedCard extends StatelessWidget {
  const new({super.key, required this.onExit});

  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.task_alt_rounded, size: 42, color: scheme.primary),
          const SizedBox(height: 12),
          Text(
            l10n.blindCompleted,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: onExit, child: Text(l10n.close)),
        ],
      ),
    );
  }
}
