import 'package:ssb_runner/platform/leaderboard/leaderboard_credential_store.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_credentials.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_process.dart';

const String _securityExecutable = '/usr/bin/security';
const String _keychainService = 'com.ssbrunner.leaderboard';
const String _keychainAccount = 'identity';
const int _itemNotFoundExitCode = 44;

/// macOS Keychain store backed by `/usr/bin/security`.
class MacosCredentialStore implements LeaderboardCredentialStore {
  const new({required this.processes});

  final LeaderboardProcessPorts processes;

  @override
  Future<LeaderboardCredentials?> read() async {
    final outcome = await _run(
      const ProcessCommand(
        executable: _securityExecutable,
        arguments: <String>[
          'find-generic-password',
          '-a',
          _keychainAccount,
          '-s',
          _keychainService,
          '-w',
        ],
      ),
    );
    if (outcome.exitCode == _itemNotFoundExitCode) {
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
        executable: _securityExecutable,
        arguments: const <String>[
          'add-generic-password',
          '-U',
          '-a',
          _keychainAccount,
          '-s',
          _keychainService,
          '-w',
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
        executable: _securityExecutable,
        arguments: <String>[
          'delete-generic-password',
          '-a',
          _keychainAccount,
          '-s',
          _keychainService,
        ],
      ),
    );
    if (outcome.exitCode != 0 && outcome.exitCode != _itemNotFoundExitCode) {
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
  'macOS keychain is unavailable',
);
