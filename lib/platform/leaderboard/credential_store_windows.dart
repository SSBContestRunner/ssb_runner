import 'dart:convert';
import 'dart:typed_data';

import 'package:ssb_runner/platform/leaderboard/credential_file_ports.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_credential_store.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_credentials.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_process.dart';

const String _powershellExecutable = 'powershell.exe';
const String _credentialFolder = 'ssb_runner';
const String _credentialFileName = 'leaderboard_credential.bin';

const String _encryptScript = r'''
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Security
$plain = [Console]::In.ReadToEnd()
$bytes = [Text.Encoding]::UTF8.GetBytes($plain)
$protected = [Security.Cryptography.ProtectedData]::Protect($bytes, $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
[Console]::Out.Write([Convert]::ToBase64String($protected))
''';

const String _decryptScript = r'''
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Security
$encoded = [Console]::In.ReadToEnd()
$bytes = [Convert]::FromBase64String($encoded)
$plain = [Security.Cryptography.ProtectedData]::Unprotect($bytes, $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
[Console]::Out.Write([Text.Encoding]::UTF8.GetString($plain))
''';

/// Windows DPAPI store writing a CurrentUser-encrypted blob under `%APPDATA%`.
class WindowsCredentialStore implements LeaderboardCredentialStore {
  const new({
    required this.environment,
    required this.processes,
    required this.files,
  });

  final Map<String, String> environment;
  final LeaderboardProcessPorts processes;
  final CredentialFilePorts files;

  @override
  Future<LeaderboardCredentials?> read() async {
    final path = _credentialPath();
    final bytes = await _readFile(path);
    if (bytes == null) {
      return null;
    }
    final outcome = await _powershell(
      _decryptScript,
      stdin: base64Encode(bytes),
    );
    return LeaderboardCredentials.tryDecode(outcome.stdout);
  }

  @override
  Future<void> save(LeaderboardCredentials credentials) async {
    final path = _credentialPath();
    final outcome = await _powershell(
      _encryptScript,
      stdin: credentials.encode(),
    );
    final encrypted = _decodeBase64(outcome.stdout);
    try {
      await files.ensureParent(path);
      await files.write(path, encrypted);
    } on Object {
      _fail();
    }
  }

  @override
  Future<void> clear() async {
    final path = _credentialPath();
    try {
      await files.delete(path);
    } on Object {
      _fail();
    }
  }

  String _credentialPath() {
    final appData = environment['APPDATA'];
    if (appData == null || appData.isEmpty) {
      _fail();
    }
    final root = appData.replaceFirst(RegExp(r'[\\/]+$'), '');
    return '$root\\$_credentialFolder\\$_credentialFileName';
  }

  Future<Uint8List?> _readFile(String path) async {
    try {
      return await files.read(path);
    } on Object {
      _fail();
    }
  }

  Future<ProcessOutcome> _powershell(
    String script, {
    required String stdin,
  }) async {
    final outcome = await _run(
      ProcessCommand(
        executable: _powershellExecutable,
        arguments: <String>[
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          script,
        ],
        stdin: stdin,
      ),
    );
    if (outcome.exitCode != 0) {
      _fail();
    }
    return outcome;
  }

  Uint8List _decodeBase64(String output) {
    final Uint8List bytes;
    try {
      bytes = base64Decode(output.trim());
    } on FormatException {
      _fail();
    }
    if (bytes.isEmpty) {
      _fail();
    }
    return bytes;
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
  'Windows credential storage is unavailable',
);
