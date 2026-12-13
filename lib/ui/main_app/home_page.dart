import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/contest_run/new/contest_data_manager.dart';
import 'package:ssb_runner/contest_run/new/contest_input_handler.dart';
import 'package:ssb_runner/contest_run/new/contest_manager.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/ui/main_app/exit_flow.dart';
import 'package:ssb_runner/ui/main_page/main_page.dart';

class HomePage extends StatelessWidget {
  const new({super.key, required this._settings, this.onHandover});

  final AppSettings _settings;

  /// Stops the page so another tab can take over the single instance.
  final AsyncAction? onHandover;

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
      child: Scaffold(
        body: MainPage(enableFirstLaunchPrompt: true, onHandover: onHandover),
      ),
    );
  }
}
