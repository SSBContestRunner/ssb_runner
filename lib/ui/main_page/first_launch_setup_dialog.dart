import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/constants.dart';
import 'package:ssb_runner/common/normalize_callsign.dart';
import 'package:ssb_runner/common/upper_case_formatter.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// First-launch setup: callsign and practice duration on one screen.
///
/// Closing the dialog by any path other than "Finish setup" (later button,
/// `Esc`, barrier tap) persists [AppSettings.firstLaunchSetupDismissed] so the
/// prompt never opens automatically again. Its values are left untouched.
Future<void> showFirstLaunchSetupDialog(
  BuildContext context, {
  required AppSettings settings,
}) async {
  final completed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => _FirstLaunchSetupDialog(settings: settings),
  );
  if (completed == true) return;
  // The window may have closed while the dialog was up; writing to prefs is
  // still fine, but the tree must not be touched after unmounting.
  if (!context.mounted) return;
  settings.firstLaunchSetupDismissed = true;
}

class _FirstLaunchSetupDialog extends StatefulWidget {
  const new({required this.settings});

  final AppSettings settings;

  @override
  State<_FirstLaunchSetupDialog> createState() =>
      _FirstLaunchSetupDialogState();
}

class _FirstLaunchSetupDialogState extends State<_FirstLaunchSetupDialog> {
  late final TextEditingController _callsignController;
  late final TextEditingController _durationController;
  final _callsignFocus = FocusNode();
  final _durationFocus = FocusNode();
  String? _callsignError;
  String? _durationError;

  @override
  void initState() {
    super.initState();
    final settings = widget.settings;
    _callsignController = TextEditingController(text: settings.stationCallsign);
    _callsignFocus.addListener(_uppercaseCallsignOnBlur);
    // D3: never prefill a default duration; a fresh install starts empty.
    _durationController = TextEditingController(
      text: settings.contestDuration > 0
          ? settings.contestDuration.toString()
          : '',
    );
  }

  /// A composition that was still open when the field lost focus never reaches
  /// the formatter, so the committed text is normalized here.
  void _uppercaseCallsignOnBlur() {
    if (_callsignFocus.hasFocus) {
      return;
    }
    final normalized = uppercaseFieldOnBlur(_callsignController);
    if (normalized == null || _callsignError == null) {
      return;
    }
    setState(() => _callsignError = null);
  }

  @override
  void dispose() {
    _callsignController.dispose();
    _durationController.dispose();
    _callsignFocus.dispose();
    _durationFocus.dispose();
    super.dispose();
  }

  bool get _callsignNeedsFocus => _callsignController.text.trim().isEmpty;

  void _submit() {
    final l10n = AppLocalizations.of(context);
    final callsign = normalizeCallsign(_callsignController.text);
    final parsedDuration = int.tryParse(_durationController.text.trim());

    final callsignError = callsign.isEmpty ? l10n.callsignRequired : null;
    String? durationError;
    if (parsedDuration == null || parsedDuration <= 0) {
      durationError = l10n.durationRequired;
    } else if (parsedDuration > maxDurationInMinutesPerRun) {
      durationError = l10n.maxDurationWarning(maxDurationInMinutesPerRun);
    }

    setState(() {
      _callsignError = callsignError;
      _durationError = durationError;
    });

    if (callsignError != null) {
      _callsignFocus.requestFocus();
      return;
    }
    if (durationError != null) {
      _durationFocus.requestFocus();
      return;
    }

    widget.settings
      ..stationCallsign = callsign
      ..contestDuration = parsedDuration!
      ..firstLaunchSetupDismissed = true;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final media = MediaQuery.sizeOf(context);
    final settings = widget.settings;
    final definition = ContestRegistry.byId(settings.effectiveContestId);
    final mode = TrainingMode.fromId(settings.effectiveModeId);
    final difficulty = TrainingDifficulty.fromId(
      settings.effectiveDifficultyId,
    );

    return AlertDialog(
      title: Text(l10n.firstLaunchTitle),
      content: SizedBox(
        width: 440,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: media.height * 0.72),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                Text(
                  l10n.firstLaunchSubtitle,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                TextField(
                  key: const Key('firstLaunchCallsignField'),
                  controller: _callsignController,
                  focusNode: _callsignFocus,
                  autofocus: _callsignNeedsFocus,
                  textInputAction: TextInputAction.next,
                  textCapitalization: TextCapitalization.characters,
                  inputFormatters: [
                    UpperCaseTextFormatter(),
                    LengthLimitingTextInputFormatter(maxCallsignLength),
                    FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9/]')),
                  ],
                  decoration: InputDecoration(
                    labelText: l10n.stationCallsignLabel,
                    hintText: l10n.firstLaunchCallsignHint,
                    errorText: _callsignError,
                  ),
                  onChanged: (_) {
                    if (_callsignError == null) return;
                    setState(() => _callsignError = null);
                  },
                ),
                TextField(
                  key: const Key('firstLaunchDurationField'),
                  controller: _durationController,
                  focusNode: _durationFocus,
                  autofocus: !_callsignNeedsFocus,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText: l10n.durationLabel,
                    suffixText: l10n.durationUnit,
                    helperText: l10n.firstLaunchDurationHelper(
                      maxDurationInMinutesPerRun,
                    ),
                    errorText: _durationError,
                  ),
                  onChanged: (_) {
                    if (_durationError == null) return;
                    setState(() => _durationError = null);
                  },
                  onSubmitted: (_) => _submit(),
                ),
                Text(
                  l10n.firstLaunchDefaultsNote(
                    definition.name,
                    l10n.trainingModeLabel(mode),
                    l10n.trainingDifficultyLabel(difficulty),
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('firstLaunchLaterButton'),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.firstLaunchLater),
        ),
        FilledButton(
          key: const Key('firstLaunchConfirmButton'),
          onPressed: _submit,
          child: Text(l10n.firstLaunchConfirm),
        ),
      ],
    );
  }
}
