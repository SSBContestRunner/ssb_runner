import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/ui/listening_review/qso_mark_failure_toaster.dart';

import '../../helpers/riverpod_test_harness.dart';
import '../listening_review/listening_review_ui_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations l10n;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
  });

  testWidgets('a new settlement failure raises one toast', (tester) async {
    final harness = await ReviewHarness.create();
    addTearDown(harness.dispose);
    final failures = StreamController<String>.broadcast();
    addTearDown(failures.close);

    await pumpScopedApp(
      tester,
      Scaffold(body: SettlementFailureToaster(key: UniqueKey())),
      overrides: [
        ...harness.overrides,
        settlementFailureProvider.overrideWith((ref) => failures.stream),
      ],
    );
    await tester.pump();

    failures.add('settlement failed');
    await pumpToastFrames(tester);

    expect(find.text(l10n.settlementFailed), findsOneWidget);

    // A refresh that keeps the previous value must not repeat the toast.
    ProviderScope.containerOf(
      tester.element(find.byType(SettlementFailureToaster)),
      listen: false,
    ).invalidate(settlementFailureProvider);
    await pumpToastFrames(tester);

    expect(find.text(l10n.settlementFailed), findsOneWidget);

    await settleToasts(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a stream error without a value stays silent', (tester) async {
    final harness = await ReviewHarness.create();
    addTearDown(harness.dispose);

    await pumpScopedApp(
      tester,
      Scaffold(body: SettlementFailureToaster(key: UniqueKey())),
      overrides: [
        ...harness.overrides,
        settlementFailureProvider.overrideWith(
          (ref) => Stream<String>.error(StateError('boom')),
        ),
      ],
    );
    await tester.pump();
    await pumpToastFrames(tester);

    expect(find.text(l10n.settlementFailed), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
