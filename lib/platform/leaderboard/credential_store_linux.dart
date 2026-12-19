import 'package:ssb_runner/platform/leaderboard/leaderboard_credential_store.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_credentials.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_process.dart';

const String _secretToolExecutable = 'secret-tool';
const String _service = 'com.ssbrunner.leaderboard';
const String _account = 'identity';
const String _label = '--label=SSB Runner leaderboard';
const int _notFoundExitCode = 1;

/// Linux libsecret store backed by `secret-tool`.
class LinuxCredentialStore implements LeaderboardCredentialStore {
  const new({required this.processes});

  final LeaderboardProcessPorts processes;

  @override
  Future<LeaderboardCredentials?> read() async {
    final outcome = await _run(
      const ProcessCommand(
        executable: _secretToolExecutable,
        arguments: <String>['lookup', 'service', _service, 'account', _account],
      ),
    );
    if (outcome.exitCode == _notFoundExitCode) {
      return null;
    }
    if (outcome.exitCode != 0) {
      _fail();
    }
    return LeaderboardCredentials.tryDecode(outcome.stdout);
  }

  @override
  Future<void> save(LeaderboardCredentials credentials) async {
    final outcome = await _run(
      ProcessCommand(
        executable: _secretToolExecutable,
        arguments: const <String>[
          'store',
          _label,
          'service',
          _service,
          'account',
          _account,
        ],
        stdin: credentials.encode(),
      ),
    );
    if (outcome.exitCode != 0) {
      _fail();
    }
  }

  @override
  Future<void> clear() async {
    final outcome = await _run(
      const ProcessCommand(
        executable: _secretToolExecutable,
        arguments: <String>['clear', 'service', _service, 'account', _account],
      ),
    );
    if (outcome.exitCode != 0) {
      _fail();
    }
  }

  Future<ProcessOutcome> _run(ProcessCommand command) async {
    try {
      return await runLeaderboardProcess(command, ports: processes);
    } on Object {
      _fail();
    }
  }
}

Never _fail() => throw const LeaderboardCredentialStoreUnavailable(
  'Linux secret-tool is unavailable',
);
