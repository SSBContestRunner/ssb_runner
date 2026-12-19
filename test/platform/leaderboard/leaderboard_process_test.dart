import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/leaderboard/leaderboard_process.dart';

class _FakeStdin implements IOSink {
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

class _FakeProcess implements Process {
  new(Future<ProcessOutcome> Function(String input) handler) {
    _outcome = Completer<ProcessOutcome>();
    _stdin = _FakeStdin((input) async {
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
  late final _FakeStdin _stdin;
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

void main() {
  test('runs commands without stdin through the run port', () async {
    final calls = <ProcessCommand>[];
    final ports = LeaderboardProcessPorts(
      run: (executable, arguments) async {
        calls.add(ProcessCommand(executable: executable, arguments: arguments));
        return ProcessResult(1, 7, 'out', 'err');
      },
    );

    final outcome = await runLeaderboardProcess(
      const ProcessCommand(
        executable: '/usr/bin/security',
        arguments: <String>['find-generic-password'],
      ),
      ports: ports,
    );

    expect(outcome.exitCode, 7);
    expect(outcome.stdout, 'out');
    expect(outcome.stderr, 'err');
    expect(calls.single.executable, '/usr/bin/security');
    expect(calls.single.arguments, <String>['find-generic-password']);
  });

  test('writes stdin when present and collects process output', () async {
    String? receivedStdin;
    String? receivedExecutable;
    final ports = LeaderboardProcessPorts(
      start: (executable, arguments) async {
        receivedExecutable = executable;
        return _FakeProcess((input) async {
          receivedStdin = input;
          return const ProcessOutcome(
            exitCode: 3,
            stdout: 'secret-out',
            stderr: 'warn',
          );
        });
      },
    );

    final outcome = await runLeaderboardProcess(
      const ProcessCommand(
        executable: 'tool',
        arguments: <String>['store'],
        stdin: 'payload',
      ),
      ports: ports,
    );

    expect(receivedExecutable, 'tool');
    expect(receivedStdin, 'payload');
    expect(outcome.exitCode, 3);
    expect(outcome.stdout, 'secret-out');
    expect(outcome.stderr, 'warn');
  });

  test('default ports reference the dart:io process APIs', () {
    const ports = LeaderboardProcessPorts();

    expect(ports.run, isNotNull);
    expect(ports.start, isNotNull);
  });
}
