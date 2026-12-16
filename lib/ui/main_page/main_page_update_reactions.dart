import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/common/app_info.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/update/update_providers.dart';
import 'package:ssb_runner/update/update.dart';

/// Keeps the desktop update startup wiring out of the main page import graph.
class MainPageUpdateReactions {
  const new({required this.ref, required this.context});

  final WidgetRef ref;
  final BuildContext context;

  void startIfReady() {
    if (!PlatformCapabilities.supportsInAppUpdate) {
      return;
    }
    if (ref.read(appBootProvider) is AppBootReady) {
      unawaited(ref.read(updateControllerProvider.notifier).start());
    }
  }

  void listenStartupOutcome() {
    ref.listen(updateControllerProvider.select((s) => s.check.startupOutcome), (
      previous,
      outcome,
    ) {
      _showStartupOutcome(outcome);
    });
  }

  void _showStartupOutcome(UpdateStartupOutcome outcome) {
    if (outcome == UpdateStartupOutcome.none) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    final message = outcome == UpdateStartupOutcome.succeeded
        ? l10n.updateInstalledSuccess('v${AppInfo.version ?? ''}')
        : l10n.updateInstalledFailed;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
    ref.read(updateControllerProvider.notifier).consumeStartupOutcome();
  }
}
