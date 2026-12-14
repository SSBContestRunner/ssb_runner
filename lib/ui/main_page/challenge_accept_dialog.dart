import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/share_payload.dart';
import 'package:ssb_runner/ui/main_page/challenge_armed_banner.dart';

Future<void> showChallengeAcceptDialog(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  return showDialog(
    context: context,
    builder: (_) => ChallengeAcceptDialog(
      settings: container.read(appSettingsProvider),
      contestManager: container.read(contestManagerProvider),
    ),
  );
}

/// Paste-to-challenge entry (design §6.3).
class ChallengeAcceptDialog extends StatefulWidget {
  const new({super.key, this.settings, this.contestManager});

  final AppSettings? settings;
  final ContestManager? contestManager;

  @override
  State<ChallengeAcceptDialog> createState() => _ChallengeAcceptDialogState();
}

class _ChallengeAcceptDialogState extends State<ChallengeAcceptDialog> {
  final TextEditingController _controller = TextEditingController();
  SharePayload? _payload;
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
        _parseFailed = false;
      });
      return;
    }
    final parsed = SharePayload.tryExtract(text);
    setState(() {
      _payload = parsed;
      _parseFailed = parsed == null;
    });
  }

  void _arm() {
    final payload = _payload;
    if (payload == null) return;
    final l10n = AppLocalizations.of(context);
    final settings =
        widget.settings ??
        ProviderScope.containerOf(
          context,
          listen: false,
        ).read<AppSettings>(appSettingsProvider);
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
    final manager =
        widget.contestManager ??
        ProviderScope.containerOf(
          context,
          listen: false,
        ).read<ContestManager>(contestManagerProvider);
    final running = manager.isContestRunning;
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
              TextField(
                key: const Key('challengeInput'),
                controller: _controller,
                minLines: 4,
                maxLines: 8,
                onChanged: _parse,
                decoration: InputDecoration(
                  hintText: l10n.challengeDialogPlaceholder,
                  border: const OutlineInputBorder(),
                ),
              ),
              if (_parseFailed) ...[
                const SizedBox(height: 8),
                Text(
                  l10n.challengeParseError,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              if (payload != null) ...[
                const SizedBox(height: 12),
                _PayloadPreview(payload: payload),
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
}

class _PayloadPreview extends StatelessWidget {
  const new({required this.payload});

  final SharePayload payload;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final definition = ContestRegistry.byIdOrNull(payload.contestId);
    final contest = definition?.name ?? payload.contestId;
    final target = payload.callsign ?? l10n.challengeAnonymous;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.emoji_events_outlined,
                size: 16,
                color: scheme.tertiary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  contest,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            l10n.challengeArmedDetail(
              contest,
              l10n.trainingModeLabelById(payload.modeId),
              l10n.trainingDifficultyLabelById(payload.difficultyId),
              payload.durationMinutes,
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 2),
          Text(
            l10n.challengeTargetLine(target, payload.score),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 2),
          Text(
            '${l10n.incomingAccentFieldLabel}: '
            '${l10n.incomingAccentLabel(IncomingAccent.fromId(payload.accentId))}',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
