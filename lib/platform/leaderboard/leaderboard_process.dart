import 'dart:convert';
import 'dart:io';

/// One child-process invocation; secrets travel through [stdin], never args.
class ProcessCommand {
  const new({required this.executable, required this.arguments, this.stdin});

  final String executable;
  final List<String> arguments;
  final String? stdin;
}

/// Captured result of a child-process invocation.
class ProcessOutcome {
  const new({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
}

/// Process seams whose defaults are the `dart:io` implementations.
class LeaderboardProcessPorts {
  const new({this.run = Process.run, this.start = Process.start});

  final Future<ProcessResult> Function(String, List<String>) run;
  final Future<Process> Function(String, List<String>) start;
}

/// Runs [command] through [ports], writing [ProcessCommand.stdin] when present.
Future<ProcessOutcome> runLeaderboardProcess(
  ProcessCommand command, {
  LeaderboardProcessPorts ports = const LeaderboardProcessPorts(),
}) async {
  final stdin = command.stdin;
  if (stdin == null) {
    final result = await ports.run(command.executable, command.arguments);
    return ProcessOutcome(
      exitCode: result.exitCode,
      stdout: '${result.stdout}',
      stderr: '${result.stderr}',
    );
  }
  final process = await ports.start(command.executable, command.arguments);
  process.stdin.write(stdin);
  await process.stdin.close();
  final stdoutFuture = process.stdout.transform(utf8.decoder).join();
  final stderrFuture = process.stderr.transform(utf8.decoder).join();
  final exitCode = await process.exitCode;
  return ProcessOutcome(
    exitCode: exitCode,
    stdout: await stdoutFuture,
    stderr: await stderrFuture,
  );
}
