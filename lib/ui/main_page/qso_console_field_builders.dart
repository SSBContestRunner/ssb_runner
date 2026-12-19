import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/constants.dart';
import 'package:ssb_runner/common/upper_case_formatter.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/ui/main_page/qso_field.dart';

/// Shared editable bindings for one QSO console cell builder.
typedef QsoEditableCellBindings = ({
  double height,
  TextEditingController controller,
  FocusNode focusNode,
  bool locked,
  ValueChanged<String> onChanged,
});

/// Builds the operator callsign input cell.
Widget buildQsoCallField(
  AppLocalizations l10n,
  QsoEditableCellBindings cell, {
  Widget? suffixIcon,
}) {
  return QsoField(
    style: (
      height: cell.height,
      striped: false,
      fillColor: null,
      horizontalPadding: 13,
    ),
    content: (
      fieldKey: const Key('call-field'),
      label: l10n.callLabel,
      suffix: l10n.autoUppercase,
      suffixIcon: suffixIcon,
    ),
    editing: (
      controller: cell.controller,
      focusNode: cell.focusNode,
      readOnly: false,
      locked: cell.locked,
      focusable: true,
      textCapitalization: TextCapitalization.characters,
      inputFormatters: [
        UpperCaseTextFormatter(),
        LengthLimitingTextInputFormatter(maxCallsignLength),
        FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9/]')),
      ],
      onChanged: cell.onChanged,
    ),
  );
}

/// Builds the fixed read-only RST cell.
Widget buildQsoRstField({
  required double height,
  required AppLocalizations l10n,
  required ColorScheme scheme,
  required TextEditingController controller,
}) {
  return QsoField(
    style: (
      height: height,
      striped: true,
      fillColor: scheme.surfaceContainerHighest,
      horizontalPadding: 10,
    ),
    content: (
      fieldKey: const Key('rst-field'),
      label: l10n.rstLabel,
      suffix: null,
      suffixIcon: null,
    ),
    editing: (
      controller: controller,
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

/// Builds the received-exchange input cell.
Widget buildQsoExchangeField(
  AppLocalizations l10n,
  QsoEditableCellBindings cell,
  RegExp allowedRegex,
) {
  return QsoField(
    style: (
      height: cell.height,
      striped: false,
      fillColor: null,
      horizontalPadding: 13,
    ),
    content: (
      fieldKey: const Key('received-exchange-field'),
      label: l10n.exchangeFieldLabel,
      suffix: null,
      suffixIcon: null,
    ),
    editing: (
      controller: cell.controller,
      focusNode: cell.focusNode,
      readOnly: false,
      locked: cell.locked,
      focusable: true,
      textCapitalization: TextCapitalization.characters,
      inputFormatters: [
        UpperCaseTextFormatter(),
        FilteringTextInputFormatter.allow(allowedRegex),
      ],
      onChanged: cell.onChanged,
    ),
  );
}
