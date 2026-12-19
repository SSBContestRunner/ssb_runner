import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';

/// Values entered in a two-field leaderboard dialog.
class LeaderboardFormValues {
  const new({required this.first, required this.second});

  final String first;
  final String second;
}

/// Asks the user to confirm abandoning the active ranked run.
Future<bool> confirmLeaderboardAbandon(BuildContext context) async {
  final l10n = AppLocalizations.of(context);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.leaderboardAbandonDialogTitle),
      content: Text(l10n.leaderboardAbandonDialogBody),
      actions: [
        TextButton(
          key: const Key('leaderboardAbandonStay'),
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(l10n.leaderboardStayAction),
        ),
        FilledButton(
          key: const Key('leaderboardAbandonConfirm'),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(l10n.leaderboardAbandonConfirm),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Prompts for the recovery code without ever logging or pre-filling it.
Future<String?> promptLeaderboardRecoveryCode(
  BuildContext context, {
  required String title,
  String? body,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _RecoveryCodeDialog(title: title, body: body),
  );
}

/// Prompts for two free-form values, such as callsign and evidence reference.
Future<LeaderboardFormValues?> promptLeaderboardForm(
  BuildContext context, {
  required String title,
  required String firstLabel,
  required String secondLabel,
}) {
  return showDialog<LeaderboardFormValues>(
    context: context,
    builder: (_) => _FormDialog(
      title: title,
      firstLabel: firstLabel,
      secondLabel: secondLabel,
    ),
  );
}

/// Shows the honesty copy behind the result share entry.
Future<void> showLeaderboardHonestyDialog(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(l10n.leaderboardResultShare),
      content: Text(l10n.leaderboardHonestyNotice),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(l10n.leaderboardResultClose),
        ),
      ],
    ),
  );
}

class _RecoveryCodeDialog extends StatefulWidget {
  const new({required this.title, this.body});

  final String title;
  final String? body;

  @override
  State<_RecoveryCodeDialog> createState() => _RecoveryCodeDialogState();
}

class _RecoveryCodeDialogState extends State<_RecoveryCodeDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final body = widget.body;
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (body != null) ...[Text(body), const SizedBox(height: 12)],
          TextField(
            key: const Key('leaderboardRecoveryCodeField'),
            controller: _controller,
            obscureText: true,
            decoration: InputDecoration(
              labelText: l10n.leaderboardRecoveryCodeLabel,
              helperText: l10n.leaderboardNeedRecoveryCode,
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.leaderboardCancel),
        ),
        FilledButton(
          key: const Key('leaderboardRecoveryConfirmButton'),
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: Text(l10n.leaderboardDialogConfirm),
        ),
      ],
    );
  }
}

class _FormDialog extends StatefulWidget {
  const new({
    required this.title,
    required this.firstLabel,
    required this.secondLabel,
  });

  final String title;
  final String firstLabel;
  final String secondLabel;

  @override
  State<_FormDialog> createState() => _FormDialogState();
}

class _FormDialogState extends State<_FormDialog> {
  final TextEditingController _first = TextEditingController();
  final TextEditingController _second = TextEditingController();

  @override
  void dispose() {
    _first.dispose();
    _second.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('leaderboardFormFirst'),
            controller: _first,
            decoration: InputDecoration(
              labelText: widget.firstLabel,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('leaderboardFormSecond'),
            controller: _second,
            decoration: InputDecoration(
              labelText: widget.secondLabel,
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.leaderboardCancel),
        ),
        FilledButton(
          key: const Key('leaderboardFormConfirmButton'),
          onPressed: () => Navigator.of(context).pop(
            LeaderboardFormValues(
              first: _first.text.trim(),
              second: _second.text.trim(),
            ),
          ),
          child: Text(l10n.leaderboardDialogConfirm),
        ),
      ],
    );
  }
}
