import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/leaderboard/credential_file_ports.dart';
import 'package:ssb_runner/platform/leaderboard/credential_store.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_process.dart';

const String _appData = r'C:\Users\tester\AppData\Roaming';
const String _windowsPath =
    r'C:\Users\tester\AppData\Roaming\ssb_runner\leaderboard_credential.bin';

class _RecordingSink implements IOSink {
  new(this._onClose);

  final Future<int> Function(String input) _onClose;
  final StringBuffer _buffer = StringBuffer();

  @override
  void write(Object? object) {
    _buffer.write(object);
  }

  @override
  Future<void> close() async {
    await _onClose(_buffer.toString());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _InputProcess implements Process {
  new(Future<ProcessOutcome> Function(String input) handler) {
    _outcome = Completer<ProcessOutcome>();
    _stdin = _RecordingSink((input) async {
      final result = await handler(input);
      _outcome.complete(result);
      return result.exitCode;
    });
    _stdout = Stream<List<int>>.fromFuture(
      _outcome.future.then((value) => utf8.encode(value.stdout)),
    );
    _stderr = Stream<List<int>>.fromFuture(
      _outcome.future.then((value) => utf8.encode(value.stderr)),
    );
    _exitCode = _outcome.future.then((value) => value.exitCode);
  }

  late final Completer<ProcessOutcome> _outcome;
  late final _RecordingSink _stdin;
  late final Stream<List<int>> _stdout;
  late final Stream<List<int>> _stderr;
  late final Future<int> _exitCode;

  @override
  IOSink get stdin => _stdin;

  @override
  Stream<List<int>> get stdout => _stdout;

  @override
  Stream<List<int>> get stderr => _stderr;

  @override
  Future<int> get exitCode => _exitCode;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCommandRunner {
  new(this.handler);

  Future<ProcessOutcome> Function(ProcessCommand command) handler;
  final List<ProcessCommand> commands = <ProcessCommand>[];

  LeaderboardProcessPorts get ports => LeaderboardProcessPorts(
    run: (executable, arguments) async {
      final command = ProcessCommand(
        executable: executable,
        arguments: arguments,
      );
      commands.add(command);
      final outcome = await handler(command);
      return ProcessResult(0, outcome.exitCode, outcome.stdout, outcome.stderr);
    },
    start: (executable, arguments) async {
      return _InputProcess((stdin) {
        final command = ProcessCommand(
          executable: executable,
          arguments: arguments,
          stdin: stdin,
        );
        commands.add(command);
        return handler(command);
      });
    },
  );
}

class _MemoryFiles {
  final Map<String, List<int>> files = <String, List<int>>{};
  final List<String> ensuredParents = <String>[];
  bool failEnsureParent = false;
  bool failRead = false;
  bool failWrite = false;
  bool failDelete = false;

  CredentialFilePorts get ports => CredentialFilePorts(
    ensureParent: (path) async {
      if (failEnsureParent) {
        throw const FileSystemException('ensure denied');
      }
      ensuredParents.add(path);
    },
    read: (path) async {
      if (failRead) {
        throw const FileSystemException('read denied');
      }
      final value = files[path];
      return value == null ? null : Uint8List.fromList(value);
    },
    write: (path, bytes) async {
      if (failWrite) {
        throw const FileSystemException('write denied');
      }
      files[path] = List<int>.of(bytes);
    },
    delete: (path) async {
      if (failDelete) {
        throw const FileSystemException('delete denied');
      }
      files.remove(path);
    },
  );
}

Matcher _throwsUnavailable() =>
    throwsA(isA<LeaderboardCredentialStoreUnavailable>());

const ProcessOutcome _ok = ProcessOutcome(exitCode: 0, stdout: '', stderr: '');

ProcessOutcome _macKeychain(Map<String, String> items, ProcessCommand command) {
  final operation = command.arguments.first;
  if (operation == 'add-generic-password') {
    items['identity'] = command.stdin ?? '';
    return _ok;
  }
  if (operation == 'find-generic-password') {
    final value = items['identity'];
    if (value == null) {
      return const ProcessOutcome(exitCode: 44, stdout: '', stderr: '');
    }
    return ProcessOutcome(exitCode: 0, stdout: '$value\n', stderr: '');
  }
  if (operation == 'delete-generic-password') {
    final existed = items.remove('identity') != null;
    return ProcessOutcome(exitCode: existed ? 0 : 44, stdout: '', stderr: '');
  }
  return const ProcessOutcome(exitCode: 1, stdout: '', stderr: '');
}

ProcessOutcome _linuxSecretTool(
  Map<String, String> items,
  ProcessCommand command,
) {
  final operation = command.arguments.first;
  if (operation == 'store') {
    items['identity'] = command.stdin ?? '';
    return _ok;
  }
  if (operation == 'lookup') {
    final value = items['identity'];
    if (value == null) {
      return const ProcessOutcome(exitCode: 1, stdout: '', stderr: '');
    }
    return ProcessOutcome(exitCode: 0, stdout: value, stderr: '');
  }
  if (operation == 'clear') {
    items.remove('identity');
    return _ok;
  }
  return const ProcessOutcome(exitCode: 2, stdout: '', stderr: '');
}

ProcessOutcome _windowsDpapi(ProcessCommand command) {
  final script = command.arguments.last;
  final stdin = command.stdin ?? '';
  if (!script.contains('Unprotect')) {
    final encrypted = base64Encode(utf8.encode('dpapi:$stdin'));
    return ProcessOutcome(exitCode: 0, stdout: encrypted, stderr: '');
  }
  final decoded = utf8.decode(base64Decode(stdin));
  if (!decoded.startsWith('dpapi:')) {
    return const ProcessOutcome(exitCode: 1, stdout: '', stderr: '');
  }
  return ProcessOutcome(
    exitCode: 0,
    stdout: decoded.substring('dpapi:'.length),
    stderr: '',
  );
}

LeaderboardCredentialStore _nativeStore({
  required String operatingSystem,
  required _FakeCommandRunner runner,
  _MemoryFiles? files,
  Map<String, String> environment = const <String, String>{},
}) {
  return NativeLeaderboardCredentialStore(
    operatingSystem: operatingSystem,
    environment: environment,
    processes: runner.ports,
    files: files?.ports ?? const CredentialFilePorts(),
  );
}

const LeaderboardCredentials _credentials = LeaderboardCredentials(
  playerId: 'pl_player',
  publicId: 'pb_public',
  token: 'bearer-token',
);

void main() {
  group('macOS keychain backend', () {
    test('saves, reads and clears through /usr/bin/security', () async {
      final items = <String, String>{};
      final runner = _FakeCommandRunner(
        (command) async => _macKeychain(items, command),
      );
      final store = _nativeStore(operatingSystem: 'macos', runner: runner);

      await store.save(_credentials);

      final save = runner.commands.single;
      expect(save.executable, '/usr/bin/security');
      expect(save.arguments, <String>[
        'add-generic-password',
        '-U',
        '-a',
        'identity',
        '-s',
        'com.ssbrunner.leaderboard',
        '-w',
      ]);
      expect(save.arguments.join(' '), isNot(contains('bearer-token')));
      expect(save.stdin, _credentials.encode());

      final read = await store.read();
      expect(read?.playerId, 'pl_player');
      expect(read?.publicId, 'pb_public');
      expect(read?.token, 'bearer-token');

      await store.clear();
      expect(items, isEmpty);
      expect(await store.read(), isNull);
      await store.clear();
    });

    test('returns null for malformed stored credentials', () async {
      final items = <String, String>{'identity': '{broken'};
      final runner = _FakeCommandRunner(
        (command) async => _macKeychain(items, command),
      );
      final store = _nativeStore(operatingSystem: 'macos', runner: runner);

      expect(await store.read(), isNull);
    });

    test('maps non-zero command exits to unavailable', () async {
      final runner = _FakeCommandRunner(
        (command) async =>
            const ProcessOutcome(exitCode: 36, stdout: '', stderr: ''),
      );
      final store = _nativeStore(operatingSystem: 'macos', runner: runner);

      await expectLater(store.read(), _throwsUnavailable());
      await expectLater(store.save(_credentials), _throwsUnavailable());
      await expectLater(store.clear(), _throwsUnavailable());
    });

    test('maps a missing security binary to unavailable', () async {
      final runner = _FakeCommandRunner(
        (command) async => throw ProcessException(command.executable, const []),
      );
      final store = _nativeStore(operatingSystem: 'macos', runner: runner);

      await expectLater(store.read(), _throwsUnavailable());
      await expectLater(store.save(_credentials), _throwsUnavailable());
      await expectLater(store.clear(), _throwsUnavailable());
    });
  });

  group('Linux secret-tool backend', () {
    test('saves, reads and clears through secret-tool', () async {
      final items = <String, String>{};
      final runner = _FakeCommandRunner(
        (command) async => _linuxSecretTool(items, command),
      );
      final store = _nativeStore(operatingSystem: 'linux', runner: runner);

      await store.save(_credentials);

      final save = runner.commands.single;
      expect(save.executable, 'secret-tool');
      expect(save.arguments, <String>[
        'store',
        '--label=SSB Runner leaderboard',
        'service',
        'com.ssbrunner.leaderboard',
        'account',
        'identity',
      ]);
      expect(save.arguments.join(' '), isNot(contains('bearer-token')));
      expect(save.stdin, _credentials.encode());

      final read = await store.read();
      expect(read?.playerId, 'pl_player');
      expect(read?.token, 'bearer-token');

      await store.clear();
      expect(await store.read(), isNull);
    });

    test('returns null when the item is absent or malformed', () async {
      final items = <String, String>{};
      final runner = _FakeCommandRunner(
        (command) async => _linuxSecretTool(items, command),
      );
      final store = _nativeStore(operatingSystem: 'linux', runner: runner);

      expect(await store.read(), isNull);

      items['identity'] = '';
      expect(await store.read(), isNull);

      items['identity'] = '{broken';
      expect(await store.read(), isNull);
    });

    test('maps non-zero exits to unavailable', () async {
      final runner = _FakeCommandRunner(
        (command) async =>
            const ProcessOutcome(exitCode: 2, stdout: '', stderr: ''),
      );
      final store = _nativeStore(operatingSystem: 'linux', runner: runner);

      await expectLater(store.read(), _throwsUnavailable());
      await expectLater(store.save(_credentials), _throwsUnavailable());
      await expectLater(store.clear(), _throwsUnavailable());
    });

    test('maps a missing secret-tool binary to unavailable', () async {
      final runner = _FakeCommandRunner(
        (command) async => throw ProcessException(command.executable, const []),
      );
      final store = _nativeStore(operatingSystem: 'linux', runner: runner);

      await expectLater(store.read(), _throwsUnavailable());
      await expectLater(store.save(_credentials), _throwsUnavailable());
      await expectLater(store.clear(), _throwsUnavailable());
    });
  });

  group('Windows DPAPI backend', () {
    test('encrypts via PowerShell stdin and round-trips the file', () async {
      final files = _MemoryFiles();
      final runner = _FakeCommandRunner((command) async {
        return _windowsDpapi(command);
      });
      final store = _nativeStore(
        operatingSystem: 'windows',
        runner: runner,
        files: files,
        environment: const <String, String>{'APPDATA': _appData},
      );

      await store.save(_credentials);

      expect(files.ensuredParents, <String>[_windowsPath]);
      expect(files.files.keys, <String>[_windowsPath]);
      final save = runner.commands.single;
      expect(save.executable, 'powershell.exe');
      expect(save.arguments.take(3), <String>[
        '-NoProfile',
        '-NonInteractive',
        '-Command',
      ]);
      expect(save.arguments.join(' '), isNot(contains('bearer-token')));
      expect(save.stdin, _credentials.encode());

      final read = await store.read();
      expect(read?.playerId, 'pl_player');
      expect(read?.publicId, 'pb_public');
      expect(read?.token, 'bearer-token');

      await store.clear();
      expect(files.files, isEmpty);
    });

    test('normalises a trailing separator in APPDATA', () async {
      final files = _MemoryFiles();
      final runner = _FakeCommandRunner(
        (command) async => _windowsDpapi(command),
      );
      final store = _nativeStore(
        operatingSystem: 'windows',
        runner: runner,
        files: files,
        environment: const <String, String>{
          'APPDATA': r'C:\Users\tester\AppData\Roaming\',
        },
      );

      await store.save(_credentials);

      expect(files.ensuredParents, <String>[_windowsPath]);
    });

    test('returns null when no encrypted file exists', () async {
      final files = _MemoryFiles();
      final runner = _FakeCommandRunner(
        (command) async => _windowsDpapi(command),
      );
      final store = _nativeStore(
        operatingSystem: 'windows',
        runner: runner,
        files: files,
        environment: const <String, String>{'APPDATA': _appData},
      );

      expect(await store.read(), isNull);
      expect(runner.commands, isEmpty);
    });

    test(
      'returns null when decrypted content is not valid credentials',
      () async {
        final files = _MemoryFiles();
        files.files[_windowsPath] = utf8.encode('dpapi:{broken');
        final runner = _FakeCommandRunner(
          (command) async => _windowsDpapi(command),
        );
        final store = _nativeStore(
          operatingSystem: 'windows',
          runner: runner,
          files: files,
          environment: const <String, String>{'APPDATA': _appData},
        );

        expect(await store.read(), isNull);
      },
    );

    test('fails closed when APPDATA is missing or empty', () async {
      final runner = _FakeCommandRunner(
        (command) async => _windowsDpapi(command),
      );
      for (final environment in <Map<String, String>>[
        const <String, String>{},
        const <String, String>{'APPDATA': ''},
      ]) {
        final store = _nativeStore(
          operatingSystem: 'windows',
          runner: runner,
          files: _MemoryFiles(),
          environment: environment,
        );

        await expectLater(store.read(), _throwsUnavailable());
        await expectLater(store.save(_credentials), _throwsUnavailable());
        await expectLater(store.clear(), _throwsUnavailable());
      }
    });

    test(
      'fails closed on invalid, empty or failed PowerShell output',
      () async {
        final files = _MemoryFiles();
        final runner = _FakeCommandRunner(
          (command) async => _windowsDpapi(command),
        );
        final store = _nativeStore(
          operatingSystem: 'windows',
          runner: runner,
          files: files,
          environment: const <String, String>{'APPDATA': _appData},
        );

        runner.handler = (command) async =>
            const ProcessOutcome(exitCode: 0, stdout: '***', stderr: '');
        await expectLater(store.save(_credentials), _throwsUnavailable());

        runner.handler = (command) async => _ok;
        await expectLater(store.save(_credentials), _throwsUnavailable());

        runner.handler = (command) async =>
            const ProcessOutcome(exitCode: 5, stdout: '', stderr: '');
        await expectLater(store.save(_credentials), _throwsUnavailable());
        files.files[_windowsPath] = utf8.encode('dpapi:payload');
        await expectLater(store.read(), _throwsUnavailable());

        runner.handler = (command) async =>
            throw ProcessException(command.executable, const []);
        await expectLater(store.save(_credentials), _throwsUnavailable());
      },
    );

    test('maps file failures to unavailable', () async {
      final files = _MemoryFiles();
      final runner = _FakeCommandRunner(
        (command) async => _windowsDpapi(command),
      );
      final store = _nativeStore(
        operatingSystem: 'windows',
        runner: runner,
        files: files,
        environment: const <String, String>{'APPDATA': _appData},
      );

      files.failEnsureParent = true;
      await expectLater(store.save(_credentials), _throwsUnavailable());

      files
        ..failEnsureParent = false
        ..failWrite = true;
      await expectLater(store.save(_credentials), _throwsUnavailable());
      files
        ..failWrite = false
        ..failRead = true;
      await expectLater(store.read(), _throwsUnavailable());
      files
        ..failRead = false
        ..failDelete = true;
      await expectLater(store.clear(), _throwsUnavailable());
      files.failDelete = false;
    });
  });

  group('platform dispatch', () {
    test('unsupported platforms fail closed for every operation', () async {
      final runner = _FakeCommandRunner((command) async => _ok);
      final store = _nativeStore(operatingSystem: 'android', runner: runner);

      await expectLater(store.read(), _throwsUnavailable());
      await expectLater(store.save(_credentials), _throwsUnavailable());
      await expectLater(store.clear(), _throwsUnavailable());
    });

    test('factory builds the native store', () {
      final store = createLeaderboardCredentialStore();

      expect(store, isA<NativeLeaderboardCredentialStore>());
      expect(store, isA<LeaderboardCredentialStore>());
    });

    test('defaults read host platform and environment without calls', () {
      final runner = _FakeCommandRunner((command) async => _ok);
      final store = NativeLeaderboardCredentialStore(processes: runner.ports);

      expect(store, isA<LeaderboardCredentialStore>());
      expect(runner.commands, isEmpty);
    });
  });
}
