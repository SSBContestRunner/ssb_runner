import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/ui/main_page/main_page.dart';

class HomePage extends StatelessWidget {
  final AppSettings _settings;

  const HomePage({super.key, required this._settings});

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider(create: (context) => ContestInputHandler()),
        RepositoryProvider<AppSettings>.value(value: _settings),
        RepositoryProvider(
          create: (context) => ContestDataManager(
            audioLoader: context.read(),
            audioPlayer: context.read(),
            appSettings: context.read(),
            appDatabase: context.read(),
            callsignLoader: context.read(),
            dxccManager: context.read(),
            inputHandler: context.read(),
          ),
        ),
        RepositoryProvider(
          create: (context) =>
              ContestManager(contestDataManager: context.read()),
        ),
        RepositoryProvider(
          create: (context) {
            final contestManager = context.read<ContestManager>();
            return contestManager.contestTimer;
          },
        ),
      ],
      child: const Scaffold(body: MainPage(enableFirstLaunchPrompt: true)),
    );
  }
}
