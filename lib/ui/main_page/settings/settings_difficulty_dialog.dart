import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';

/// Shows the shared confirmation dialog used by difficulty draft guards.
///
/// Resolves to true only when the accept button is pressed.
Future<bool> showDifficultyConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String accept,
}) async {
  final l10n = AppLocalizations.of(context);
  final accepted = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(accept),
        ),
      ],
    ),
  );
  return accepted ?? false;
}
