import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/platform/restart/restart_app_native.dart';

void main() {
  test('completes without restarting or ending the process', () async {
    final processBefore = pid;

    final restart = restartApplication();
    expect(restart, isA<Future<void>>());
    await expectLater(restart, completes);

    // Desktop restarts are left to the user, so the call leaves this process
    // (and its pid) untouched.
    expect(pid, processBefore);
  });
}
