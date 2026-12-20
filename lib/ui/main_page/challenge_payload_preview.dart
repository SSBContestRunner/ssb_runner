import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/training/share_payload.dart';

/// Preview of a pasted challenge token before it is armed.
class ChallengePayloadPreview extends StatelessWidget {
  const new({super.key, required this.payload});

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
          _buildHeader(context, contest, scheme),
          const SizedBox(height: 6),
          Text(
            l10n.challengeArmedDetail(
              contest,
              l10n.trainingModeLabelById(payload.modeId),
              l10n.difficultyNameById(
                payload.difficultyId,
                snapshot: payload.difficultySnapshot,
              ),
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

  Widget _buildHeader(
    BuildContext context,
    String contest,
    ColorScheme scheme,
  ) => Row(
    children: [
      Icon(Icons.emoji_events_outlined, size: 16, color: scheme.tertiary),
      const SizedBox(width: 8),
      Expanded(
        child: Text(contest, style: Theme.of(context).textTheme.titleSmall),
      ),
    ],
  );
}
