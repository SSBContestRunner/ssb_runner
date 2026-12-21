import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_input.dart';
import 'package:ssb_runner/training/share_protocol/share_protocol_models.dart';
import 'package:ssb_runner/ui/main_page/challenge_display_info.dart';
import 'package:ssb_runner/ui/main_page/challenge_payload_preview.dart';
import 'package:ssb_runner/ui/main_page/share_protocol_preview.dart';

Future<void> showChallengeAcceptDialog(BuildContext context) {
  return showDialog(
    context: context,
    builder: (_) => const _ChallengeAcceptDialog(),
  );
}

/// Paste-to-challenge entry (design §6.3).
class _ChallengeAcceptDialog extends StatefulWidget {
  const new();

  @override
  State<_ChallengeAcceptDialog> createState() => _ChallengeAcceptDialogState();
}

class _ChallengeAcceptDialogState extends State<_ChallengeAcceptDialog> {
  final TextEditingController _controller = TextEditingController();
  SharePayload? _payload;
  ShareProtocolResult? _protocolResult;
  bool _parseFailed = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _parse(String text) {
    if (text.trim().isEmpty) {
      setState(() {
        _payload = null;
        _protocolResult = null;
        _parseFailed = false;
      });
      return;
    }
    final parsed = SharePayload.tryExtract(text);
    if (parsed != null) {
      setState(() {
        _payload = parsed;
        _protocolResult = null;
        _parseFailed = false;
      });
      return;
    }
    final protocol = ShareProtocolInputReader.readPaste(text);
    setState(() {
      _payload = null;
      _protocolResult = protocol.readable ? protocol : null;
      _parseFailed = !protocol.readable;
    });
  }

  void _arm() {
    final payload = _payload;
    if (payload == null) return;
    final l10n = AppLocalizations.of(context);
    final settings = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(appSettingsProvider);
    final messenger = ScaffoldMessenger.of(context);
    final pending = PendingChallenge.fromPayload(payload);
    settings.armChallenge(pending);
    Navigator.of(context).pop();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          l10n.challengeArmedToast(
            challengeTargetName(
              l10n,
              ChallengeDisplayInfo.fromPending(pending),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final running = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(contestManagerProvider).isContestRunning;
    final payload = _payload;
    final challengerVersion = payload?.appVersion;
    final versionMismatch =
        challengerVersion != null &&
        challengerVersion.isNotEmpty &&
        challengerVersion != AppInfo.version;

    return AlertDialog(
      title: Text(l10n.challengeDialogTitle),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.challengeDialogHint,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              _buildInput(l10n),
              if (_parseFailed) ...[
                const SizedBox(height: 8),
                Text(
                  l10n.challengeParseError,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              if (payload != null) ...[
                const SizedBox(height: 12),
                ChallengePayloadPreview(payload: payload),
              ],
              if (_protocolResult != null) ...[
                const SizedBox(height: 12),
                ShareProtocolReadonlyPreview(result: _protocolResult!),
              ],
              if (versionMismatch) ...[
                const SizedBox(height: 8),
                Text(
                  l10n.challengeVersionMismatch(challengerVersion),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton.icon(
          key: const Key('challengeArmButton'),
          onPressed: payload == null || running ? null : _arm,
          icon: const Icon(Icons.emoji_events_outlined, size: 18),
          label: Text(l10n.challengeArmAction),
        ),
      ],
    );
  }

  Widget _buildInput(AppLocalizations l10n) => TextField(
    key: const Key('challengeInput'),
    controller: _controller,
    minLines: 4,
    maxLines: 8,
    onChanged: _parse,
    decoration: InputDecoration(
      hintText: l10n.challengeDialogPlaceholder,
      border: const OutlineInputBorder(),
    ),
  );
}
