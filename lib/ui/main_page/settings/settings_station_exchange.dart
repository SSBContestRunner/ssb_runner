import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/upper_case_formatter.dart';
import 'package:ssb_runner/contest_type/station_exchange.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/settings/settings_issue.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/settings_providers.dart';

/// One station-configured exchange field. Shows the explicit value when set,
/// otherwise the value derived from the callsign; editing stores it explicitly.
class SettingsStationExchangeInput extends ConsumerStatefulWidget {
  const new({
    super.key,
    required this.field,
    required this.enabled,
    this.issue,
  });

  final StationExchangeField field;
  final bool enabled;
  final SettingsIssue? issue;

  @override
  ConsumerState<SettingsStationExchangeInput> createState() =>
      _SettingsStationExchangeInputState();
}

class _SettingsStationExchangeInputState
    extends ConsumerState<SettingsStationExchangeInput> {
  late final TextEditingController _controller;
  late final AppSettings _appSettings = ref.read(appSettingsProvider);
  final _focusNode = FocusNode();

  /// Competition the exchange belongs to; the parent keys the widget on it, so
  /// a contest switch rebuilds this field with a fresh controller.
  String get _definitionId => ref.read(effectiveContestProvider).id;

  @override
  void initState() {
    super.initState();
    final dxccManager = ref.read(dxccManagerProvider);
    final callsign = ref.read(stationCallsignProvider);
    final config = _appSettings.stationExchangeConfig(_definitionId);
    final resolved =
        StationExchangeContext(
          config: config,
          stationCallsign: callsign,
          dxccManager: dxccManager,
        ).valueOf(widget.field) ??
        '';
    _controller = TextEditingController(text: resolved);
    _focusNode.addListener(_uppercaseOnBlur);
  }

  /// See `SettingsCallsignField`: an IME composition that is still open when
  /// the field blurs never reaches the formatter.
  void _uppercaseOnBlur() {
    if (_focusNode.hasFocus || !mounted) {
      return;
    }
    final normalized = uppercaseFieldOnBlur(_controller);
    if (normalized == null) {
      return;
    }
    ref
        .read(settingsStateProvider.notifier)
        .setStationExchangeValue(_definitionId, widget.field.id, normalized);
  }

  @override
  Widget build(BuildContext context) {
    final spec = widget;
    final field = spec.field;
    final l10n = AppLocalizations.of(context);
    final isDerived =
        _appSettings
            .stationExchangeConfig(_definitionId)[field.id]
            ?.trim()
            .isEmpty ??
        true;

    final issue = widget.issue;

    return TextField(
      enabled: widget.enabled,
      autofocus: issue != null && widget.enabled,
      controller: _controller,
      focusNode: _focusNode,
      keyboardType: field.numeric ? TextInputType.number : TextInputType.text,
      textCapitalization: field.numeric
          ? TextCapitalization.none
          : TextCapitalization.characters,
      inputFormatters: [
        UpperCaseTextFormatter(),
        LengthLimitingTextInputFormatter(8),
        if (field.numeric)
          FilteringTextInputFormatter.digitsOnly
        else
          FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')),
      ],
      decoration: InputDecoration(
        labelText: l10n.stationFieldLabel(field.id, field.label),
        helperText:
            l10n.stationFieldHelper(field.id) ??
            field.helperText ??
            (isDerived ? l10n.defaultFromCallsign : null),
        errorText: issue == null ? null : l10n.settingsIssueMessage(issue),
      ),
      onChanged: (value) {
        ref
            .read(settingsStateProvider.notifier)
            .setStationExchangeValue(_definitionId, field.id, value);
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
