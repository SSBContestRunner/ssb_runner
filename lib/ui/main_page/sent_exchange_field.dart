import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/qso_console_providers.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/ui/main_page/qso_exchange_settings.dart';
import 'package:ssb_runner/ui/main_page/qso_field.dart';
import 'package:ssb_runner/ui/qso_result_table/qso_result_list/qso_log_providers.dart';

/// Read-only projection of the operator's own exchange (N1MM's `SentNr`).
/// Its value always points at the next QSO and comes from the same builder as
/// the audio (`ContestManager.myExchangeFor`).
class SentExchangeField extends ConsumerStatefulWidget {
  const new({super.key, required this.height});

  final double height;

  @override
  ConsumerState<SentExchangeField> createState() => _SentExchangeFieldState();
}

class _SentExchangeFieldState extends ConsumerState<SentExchangeField> {
  final _controller = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final manager = ref.read(contestManagerProvider);
    // Standby previews refresh on every persisted change.
    ref.watch(settingsStateProvider);
    final state = ref.watch(qsoConsoleStateProvider).state;
    final records = ref.watch(qsoRecordListProvider);

    final isRunning = state != null;
    // Standby previews the first QSO of the next session; while running the
    // raw row count (DUPE rows included) matches `_myExchange()`.
    final qsoNumber = isRunning ? records.length + 1 : 1;
    return _buildField(
      l10n,
      manager.myExchangeFor(qsoNumber),
      isRunning: isRunning,
    );
  }

  Widget _buildField(
    AppLocalizations l10n,
    String exchange, {
    required bool isRunning,
  }) {
    final display = exchange.isEmpty ? l10n.sentExchangeNotSet : exchange;
    if (_controller.text != display) _controller.text = display;

    return QsoField(
      style: (
        height: widget.height,
        striped: true,
        fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
        horizontalPadding: 13,
      ),
      content: (
        fieldKey: const Key('sent-exchange-field'),
        label: l10n.sentExchangeLabel,
        suffix: null,
        suffixIcon: _SentExchangeLock(
          isRunning: isRunning,
          onPressed: () => openSentExchangeSettings(context, ref),
        ),
      ),
      editing: (
        controller: _controller,
        focusNode: null,
        readOnly: true,
        locked: false,
        focusable: false,
        textCapitalization: TextCapitalization.none,
        inputFormatters: null,
        onChanged: null,
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}

class _SentExchangeLock extends StatelessWidget {
  const new({required this.isRunning, required this.onPressed});

  final bool isRunning;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;

    return Tooltip(
      message: isRunning
          ? l10n.sentExchangeLockedRunningTooltip
          : l10n.sentExchangeLockedTooltip,
      child: GestureDetector(
        onTap: isRunning ? null : onPressed,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.only(left: 2, right: 6),
          child: Icon(
            Icons.lock_outline,
            size: 14,
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
