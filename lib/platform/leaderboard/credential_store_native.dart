import 'dart:io';

import 'package:ssb_runner/platform/leaderboard/credential_file_ports.dart';
import 'package:ssb_runner/platform/leaderboard/credential_store_linux.dart';
import 'package:ssb_runner/platform/leaderboard/credential_store_macos.dart';
import 'package:ssb_runner/platform/leaderboard/credential_store_windows.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_credential_store.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_credentials.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_process.dart';

export 'leaderboard_credential_store.dart';
export 'leaderboard_credentials.dart';

/// Native credential store that selects the OS secure-storage backend.
class NativeLeaderboardCredentialStore implements LeaderboardCredentialStore {
  new({
    String? operatingSystem,
    Map<String, String>? environment,
    LeaderboardProcessPorts processes = const LeaderboardProcessPorts(),
    CredentialFilePorts files = const CredentialFilePorts(),
  }) : _backend = _backendFor(
         operatingSystem ?? Platform.operatingSystem,
         environment ?? Platform.environment,
         processes,
         files,
       );

  final LeaderboardCredentialStore _backend;

  @override
  Future<LeaderboardCredentials?> read() => _backend.read();

  @override
  Future<void> save(LeaderboardCredentials credentials) =>
      _backend.save(credentials);

  @override
  Future<void> clear() => _backend.clear();
}

LeaderboardCredentialStore _backendFor(
  String operatingSystem,
  Map<String, String> environment,
  LeaderboardProcessPorts processes,
  CredentialFilePorts files,
) => switch (operatingSystem) {
  'macos' => MacosCredentialStore(processes: processes),
  'linux' => LinuxCredentialStore(processes: processes),
  'windows' => WindowsCredentialStore(
    environment: environment,
    processes: processes,
    files: files,
  ),
  _ => const _UnsupportedCredentialStore(),
};

class _UnsupportedCredentialStore implements LeaderboardCredentialStore {
  const new();

  @override
  Future<LeaderboardCredentials?> read() async => _fail();

  @override
  Future<void> save(LeaderboardCredentials credentials) async => _fail();

  @override
  Future<void> clear() async => _fail();

  Never _fail() => throw const LeaderboardCredentialStoreUnavailable(
    'platform has no supported secure credential storage',
  );
}

/// Creates the platform credential store.
LeaderboardCredentialStore createLeaderboardCredentialStore() =>
    NativeLeaderboardCredentialStore();
