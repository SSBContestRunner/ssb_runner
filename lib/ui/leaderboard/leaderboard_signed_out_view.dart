import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/leaderboard/leaderboard_types.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_messages.dart';

/// Registration and recovery entry for signed-out players.
class LeaderboardSignedOutView extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<LeaderboardSignedOutView> createState() =>
      _LeaderboardSignedOutViewState();
}

class _LeaderboardSignedOutViewState
    extends ConsumerState<LeaderboardSignedOutView> {
  final TextEditingController _callsign = TextEditingController();
  final TextEditingController _playerId = TextEditingController();
  final TextEditingController _recoveryCode = TextEditingController();
  bool _showCallsignError = false;

  @override
  void dispose() {
    _callsign.dispose();
    _playerId.dispose();
    _recoveryCode.dispose();
    super.dispose();
  }

  Future<void> _register() async {
    final normalized = normalizeCallsign(_callsign.text);
    if (normalized == null) {
      setState(() => _showCallsignError = true);
      return;
    }
    setState(() => _showCallsignError = false);
    await ref
        .read(leaderboardAccountControllerProvider.notifier)
        .register(callsign: normalized);
  }

  Future<void> _recover() async {
    await ref
        .read(leaderboardAccountControllerProvider.notifier)
        .recover(
          playerId: _playerId.text.trim(),
          recoveryCode: _recoveryCode.text.trim(),
        );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final failure = ref.watch(
      leaderboardAccountControllerProvider.select((state) => state.failure),
    );
    final usesCookies =
        ref.watch(leaderboardEndpointProvider)?.usesCookies ?? false;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.leaderboardHonestyNotice,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          if (failure != null) ...[
            Text(
              leaderboardFailureMessage(l10n, failure),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            const SizedBox(height: 12),
          ],
          if (usesCookies)
            _WebRegisterPanel(l10n: l10n)
          else
            _buildRegisterForm(context, l10n),
          const SizedBox(height: 24),
          _buildRecoverForm(context, l10n),
        ],
      ),
    );
  }

  Widget _buildRegisterForm(BuildContext context, AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.leaderboardRegisterTitle,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        TextField(
          key: const Key('leaderboardRegisterCallsign'),
          controller: _callsign,
          decoration: InputDecoration(
            labelText: l10n.leaderboardCallsignLabel,
            border: const OutlineInputBorder(),
          ),
        ),
        if (_showCallsignError) ...[
          const SizedBox(height: 4),
          Text(
            l10n.leaderboardCallsignInvalid,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        const SizedBox(height: 8),
        FilledButton(
          key: const Key('leaderboardRegisterButton'),
          onPressed: _register,
          child: Text(l10n.leaderboardRegisterAction),
        ),
      ],
    );
  }

  Widget _buildRecoverForm(BuildContext context, AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.leaderboardRecoverTitle,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        TextField(
          key: const Key('leaderboardRecoverPlayerId'),
          controller: _playerId,
          decoration: InputDecoration(
            labelText: l10n.leaderboardPlayerIdLabel,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const Key('leaderboardRecoverCode'),
          controller: _recoveryCode,
          obscureText: true,
          decoration: InputDecoration(
            labelText: l10n.leaderboardRecoveryCodeLabel,
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const Key('leaderboardRecoverButton'),
          onPressed: _recover,
          child: Text(l10n.leaderboardRecoverAction),
        ),
      ],
    );
  }
}

class _WebRegisterPanel extends StatelessWidget {
  const new({required this.l10n});

  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final registerUrl = '${AppInfo.webBaseUrl}/leaderboard_register.html';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.leaderboardRegisterTitle,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(
          l10n.leaderboardOpenWebRegister,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 4),
        SelectableText(
          registerUrl,
          key: const Key('leaderboardWebRegisterUrl'),
        ),
        const SizedBox(height: 8),
        Text(
          l10n.leaderboardRegisterTurnstileHint,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}
