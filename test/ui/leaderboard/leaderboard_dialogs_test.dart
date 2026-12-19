import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/app_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/ui/leaderboard/leaderboard_dialogs.dart';

Widget _host(Widget child) {
  return MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  testWidgets('confirmLeaderboardAbandon returns stay and abandon outcomes', (
    tester,
  ) async {
    await tester.pumpWidget(_host(const _DialogLauncher()));
    await tester.tap(find.byKey(const Key('openAbandon')));
    await tester.pumpAndSettle();
    expect(find.text('Abandon ranked run?'), findsOneWidget);
    expect(
      find.text("Leaving consumes today's ticket quota and produces no score."),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('leaderboardAbandonStay')));
    await tester.pumpAndSettle();
    expect(find.text('result:false'), findsOneWidget);

    await tester.tap(find.byKey(const Key('openAbandon')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('leaderboardAbandonConfirm')));
    await tester.pumpAndSettle();
    expect(find.text('result:true'), findsOneWidget);
  });

  testWidgets('recovery prompt handles cancel, empty and non-empty input', (
    tester,
  ) async {
    await tester.pumpWidget(_host(const _DialogLauncher()));
    await tester.tap(find.byKey(const Key('openRecovery')));
    await tester.pumpAndSettle();
    expect(find.text('Recovery'), findsOneWidget);
    expect(find.text('Enter your recovery code.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('leaderboardRecoveryConfirmButton')));
    await tester.pumpAndSettle();
    expect(find.text('result:'), findsOneWidget);

    await tester.tap(find.byKey(const Key('openRecovery')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('leaderboardRecoveryCodeField')),
      '  secret  ',
    );
    await tester.tap(find.byKey(const Key('leaderboardRecoveryConfirmButton')));
    await tester.pumpAndSettle();
    expect(find.text('result:secret'), findsOneWidget);

    await tester.tap(find.byKey(const Key('openRecoveryBody')));
    await tester.pumpAndSettle();
    expect(find.text('Body copy'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('result:null'), findsOneWidget);
  });

  testWidgets('two-field prompt trims and returns both values', (tester) async {
    await tester.pumpWidget(_host(const _DialogLauncher()));
    await tester.tap(find.byKey(const Key('openForm')));
    await tester.pumpAndSettle();
    expect(find.text('Form'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('result:null'), findsOneWidget);

    await tester.tap(find.byKey(const Key('openForm')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('leaderboardFormFirst')),
      ' A1 ',
    );
    await tester.enterText(
      find.byKey(const Key('leaderboardFormSecond')),
      ' ref ',
    );
    await tester.tap(find.byKey(const Key('leaderboardFormConfirmButton')));
    await tester.pumpAndSettle();
    expect(find.text('result:A1|ref'), findsOneWidget);
  });

  testWidgets('honesty dialog shows the explanation and closes', (
    tester,
  ) async {
    await tester.pumpWidget(_host(const _DialogLauncher()));
    await tester.tap(find.byKey(const Key('openHonesty')));
    await tester.pumpAndSettle();
    expect(find.text('About sharing'), findsOneWidget);
    expect(
      find.textContaining('Verified only means this run matches'),
      findsOneWidget,
    );
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('About sharing'), findsNothing);
    expect(find.text('result:closed'), findsOneWidget);
  });
}

class _DialogLauncher extends StatefulWidget {
  const new();

  @override
  State<_DialogLauncher> createState() => _DialogLauncherState();
}

class _DialogLauncherState extends State<_DialogLauncher> {
  String _result = 'none';

  Future<void> _runRecovery({String? body}) async {
    final code = await promptLeaderboardRecoveryCode(
      context,
      title: body == null ? 'Recovery' : 'Delete',
      body: body,
    );
    if (!mounted) {
      return;
    }
    setState(() => _result = '$code');
  }

  Future<void> _runAbandon() async {
    final confirmed = await confirmLeaderboardAbandon(context);
    if (!mounted) {
      return;
    }
    setState(() => _result = '$confirmed');
  }

  Future<void> _runForm() async {
    final values = await promptLeaderboardForm(
      context,
      title: 'Form',
      firstLabel: 'First',
      secondLabel: 'Second',
    );
    if (!mounted) {
      return;
    }
    setState(
      () => _result = values == null
          ? 'null'
          : '${values.first}|${values.second}',
    );
  }

  Future<void> _runHonesty() async {
    await showLeaderboardHonestyDialog(context);
    if (!mounted) {
      return;
    }
    setState(() => _result = 'closed');
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text('result:$_result'),
        TextButton(
          key: const Key('openAbandon'),
          onPressed: _runAbandon,
          child: const Text('abandon'),
        ),
        TextButton(
          key: const Key('openRecovery'),
          onPressed: _runRecovery,
          child: const Text('recovery'),
        ),
        TextButton(
          key: const Key('openRecoveryBody'),
          onPressed: () => _runRecovery(body: 'Body copy'),
          child: const Text('recoveryBody'),
        ),
        TextButton(
          key: const Key('openForm'),
          onPressed: _runForm,
          child: const Text('form'),
        ),
        TextButton(
          key: const Key('openHonesty'),
          onPressed: _runHonesty,
          child: const Text('honesty'),
        ),
      ],
    );
  }
}
