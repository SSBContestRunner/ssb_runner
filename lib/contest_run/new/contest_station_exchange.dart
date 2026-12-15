import 'package:ssb_runner/contest_run/new/run_plan.dart';
import 'package:ssb_runner/contest_type/contest_definition.dart';
import 'package:ssb_runner/contest_type/contest_type.dart';
import 'package:ssb_runner/contest_type/station_exchange.dart';
import 'package:ssb_runner/contest_type/station_exchange_format.dart';
import 'package:ssb_runner/contest_type/station_exchange_validation.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';
import 'package:ssb_runner/settings/app_settings.dart';

/// Derives the operator's own exchange for a run.
///
/// While a session runs it uses the contest type frozen at start (identical to
/// what is actually transmitted); on standby it previews the next session from
/// the current settings.
class ContestStationExchange {
  const new({required this.settings, required this.dxccManager});

  final AppSettings settings;
  final DxccManager dxccManager;

  /// The operator's own exchange for the 1-based [qsoNumber].
  ///
  /// [live] is the contest type of the running session; null means standby.
  String myExchangeFor(int qsoNumber, {ContestType? live}) {
    final active = live;
    if (active != null) {
      return active.buildMyExchange(qsoNumber);
    }

    // Standby previews the effective contest: an armed replay shows the
    // recording's contest while the ordinary settings stay untouched.
    final definition = ContestRegistry.byId(settings.effectiveContestId);
    final plan = definition.myExchangePlan(
      stationCallsign: settings.stationCallsign,
      dxccManager: dxccManager,
    );
    return buildMyExchangeText(
      plan: plan,
      context: StationExchangeContext(
        config: settings.stationExchangeConfig(definition.id),
        stationCallsign: settings.stationCallsign,
        dxccManager: dxccManager,
      ),
      qsoNumber: qsoNumber,
    );
  }

  /// Configuration issues that must block a start; empty when the run is ready.
  List<String> errorsFor(RunPlan plan) {
    final callsign = settings.stationCallsign;
    // Without a callsign the exchange cannot be derived; the readiness gate in
    // the UI reports that separately, so this pre-flight stays quiet.
    if (callsign.isEmpty) {
      return const [];
    }
    final exchangePlan = plan.definition.myExchangePlan(
      stationCallsign: callsign,
      dxccManager: dxccManager,
    );
    return [
      for (final error in validateStationExchangeAll(
        plan: exchangePlan,
        context: StationExchangeContext(
          config: settings.stationExchangeConfig(plan.definition.id),
          stationCallsign: callsign,
          dxccManager: dxccManager,
        ),
      ))
        'exchange_${error.field.id}',
    ];
  }
}
