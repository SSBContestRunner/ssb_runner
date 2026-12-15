import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/constants.dart';
import 'package:ssb_runner/common/upper_case_formatter.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/state/settings_providers.dart';

/// Station callsign input.
class SettingsCallsignField extends ConsumerStatefulWidget {
  const new({super.key, required this.enabled, this.focusedIssue});

  final bool enabled;
  final SettingsIssue? focusedIssue;

  @override
  ConsumerState<SettingsCallsignField> createState() =>
      _SettingsCallsignFieldState();
}

class _SettingsCallsignFieldState extends ConsumerState<SettingsCallsignField> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_uppercaseOnBlur);
  }

  /// Commits text an IME left lowercase or composing when the field blurred;
  /// no further editing update follows that case on the web.
  void _uppercaseOnBlur() {
    if (_focusNode.hasFocus || !mounted) {
      return;
    }
    final normalized = uppercaseFieldOnBlur(_controller);
    if (normalized == null) {
      return;
    }
    ref.read(settingsStateProvider.notifier).stationCallsign = normalized;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final issue = widget.focusedIssue;
    final callsign = ref.watch(stationCallsignProvider);
    if (_controller.text != callsign) {
      _controller.text = callsign;
    }

    return TextField(
      key: const Key('station-callsign'),
      enabled: widget.enabled,
      autofocus: issue != null && widget.enabled,
      controller: _controller,
      focusNode: _focusNode,
      textCapitalization: TextCapitalization.characters,
      inputFormatters: [
        UpperCaseTextFormatter(),
        LengthLimitingTextInputFormatter(maxCallsignLength),
        FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9/]')),
      ],
      decoration: InputDecoration(
        labelText: l10n.stationCallsignLabel,
        errorText: issue == null ? null : l10n.settingsIssueMessage(issue),
      ),
      onChanged: (value) {
        ref.read(settingsStateProvider.notifier).stationCallsign = value;
      },
    );
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }
}
