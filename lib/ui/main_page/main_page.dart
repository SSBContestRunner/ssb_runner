import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/exit/exit_flow.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/state/listening_review/listening_review_migration_providers.dart';
import 'package:ssb_runner/ui/main_page/main_page_first_launch.dart';
import 'package:ssb_runner/ui/main_page/main_page_layout.dart';
import 'package:ssb_runner/ui/main_page/main_page_single_instance.dart';
import 'package:ssb_runner/ui/main_page/main_page_update_reactions.dart';
import 'package:ssb_runner/ui/main_page/share_protocol_preview.dart';

class MainPage extends ConsumerStatefulWidget {
  const new({
    super.key,
    this.startup = const (firstLaunchPrompt: false, reviewMigration: false),
    this.onHandover,
    this.installSingleInstance = installSingleInstanceHandlers,
  });

  /// Startup work that embedded layouts and tests leave off by default.
  final ({bool firstLaunchPrompt, bool reviewMigration}) startup;

  /// Stops the page so a waiting tab can take over the single instance.
  ///
  /// Null on native builds and in widget tests: the web coordinator is only
  /// installed when the surrounding app can actually release the instance.
  final AsyncAction? onHandover;

  /// Registers the callbacks with the browser coordinator. The production
  /// value is a no-op outside the browser build; tests observe it instead.
  final SingleInstanceInstaller installSingleInstance;

  @override
  ConsumerState<MainPage> createState() => _MainPageState();
}

class _MainPageState extends ConsumerState<MainPage> {
  /// Guards against re-opening the prompt within one page lifetime.
  bool _firstLaunchPrompted = false;

  /// Guards the one-shot coordinator wiring below the first frame.
  bool _singleInstanceStarted = false;

  /// The preview result currently being presented, so a rebuild cannot open
  /// a second dialog for the same inbox entry.
  ShareProtocolResult? _openingPreview;

  late final MainPageSingleInstance _singleInstance = MainPageSingleInstance(
    ref: ref,
    onHandover: widget.onHandover,
    installer: widget.installSingleInstance,
    isMounted: () => mounted,
  );

  late final MainPageUpdateReactions _updates = MainPageUpdateReactions(
    ref: ref,
    context: context,
  );

  @override
  void initState() {
    super.initState();
    // The console reads the F1–F12 table during the first build, so a repaired
    // configuration is queued before this callback runs. Consuming the flag
    // here keeps the notice to a single SnackBar per repair.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _startSingleInstance();
      _announceFunctionKeyRepair();
      _maybePromptFirstLaunch();
      _maybeStartUpdates();
      if (widget.startup.reviewMigration) {
        ref.read(listeningReviewMigrationProvider.notifier).start();
      }
    });
  }

  void _maybeStartUpdates() => _updates.startIfReady();

  /// Starts the coordinator once per page lifetime.
  void _startSingleInstance() {
    if (_singleInstanceStarted) return;
    _singleInstanceStarted = true;
    _singleInstance.start();
  }

  /// Shows the one-shot notice left behind by a repaired function-key table.
  void _announceFunctionKeyRepair() {
    final settings = ref.read(appSettingsProvider);
    if (!settings.takeFunctionKeyRepairNotice()) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context).functionKeysAutoRepaired),
      ),
    );
  }

  void _showSharePreview(ShareProtocolResult? result) {
    if (result == null || identical(result, _openingPreview)) return;
    _openingPreview = result;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => ShareProtocolPreviewDialog(result: result),
      );
      if (mounted) {
        ref.read(shareProtocolPreviewProvider.notifier).clear(result);
      }
      if (identical(_openingPreview, result)) _openingPreview = null;
    });
  }

  void _maybePromptFirstLaunch() {
    if (!widget.startup.firstLaunchPrompt || _firstLaunchPrompted) {
      return;
    }
    _firstLaunchPrompted = openFirstLaunchSetupIfIncomplete(context, ref);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      shareProtocolPreviewProvider,
      (previous, result) => _showSharePreview(result),
    );
    // Riverpod's listener does not replay the current value, so pick up a
    // preview set while MainPage was still mounting (for example boot).
    _showSharePreview(ref.read(shareProtocolPreviewProvider));
    ref.listen(sessionPhaseProvider, (previous, phase) {
      _singleInstance.trackSessionPhase(phase);
    });
    ref.listen(sessionReviewProvider, (previous, review) {
      if (review != null) {
        _singleInstance.trackReviewSaved();
      }
    });
    ref.listen(appBootProvider, (previous, next) {
      if (next is AppBootReady) {
        _maybeStartUpdates();
      }
    });
    _updates.listenStartupOutcome();

    return const MainPageLayout();
  }
}
