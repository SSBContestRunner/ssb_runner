import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/logging/redaction.dart';
import 'package:ssb_runner/platform/environment/environment_native.dart';

void main() {
  // `configureHomeCandidates` is process-wide, so every test restores it.
  tearDown(() => configureHomeCandidates(const <String>[]));

  test('records the native runtime facts in header order', () async {
    configureHomeCandidates(const <String>[]);

    final snapshot = await captureEnvironment();

    final dartVersion = Platform.version.split(' ').first;
    final osVersion =
        '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
    final arch = '${Abi.current()}';

    expect(snapshot.headerLines, hasLength(9));
    expect(snapshot.headerLines.first, 'runtime=native');
    expect(snapshot.headerLines, <String>[
      'runtime=native',
      'dart=$dartVersion',
      'os=$osVersion',
      'arch=$arch',
      'processors=${Platform.numberOfProcessors}',
      'locale=${Platform.localeName}',
      'tz=${snapshot.fields['timezone']}',
      'exe=${snapshot.fields['exe']}',
      'cwd=${snapshot.fields['cwd']}',
    ]);

    expect(snapshot.fields, hasLength(10));
    expect(snapshot.fields['runtime'], 'native');
    expect(snapshot.fields['dart'], dartVersion);
    expect(snapshot.fields['os'], Platform.operatingSystem);
    expect(snapshot.fields['os_version'], Platform.operatingSystemVersion);
    expect(snapshot.fields['arch'], arch);
    expect(snapshot.fields['processors'], Platform.numberOfProcessors);
    expect(snapshot.fields['locale'], Platform.localeName);
    expect(snapshot.fields['timezone'], isA<String>());
    expect(snapshot.fields['exe'], isA<String>());
    expect(snapshot.fields['cwd'], isA<String>());
  });

  test('redacts the registered home prefixes in exe and cwd', () async {
    final exeDirectory = File(Platform.resolvedExecutable).parent.path;
    final executableName = Platform.resolvedExecutable
        .split(Platform.pathSeparator)
        .last;
    final projectParent = Directory.current.parent.path;
    final projectName = Directory.current.path
        .split(Platform.pathSeparator)
        .last;

    configureHomeCandidates(<String>[exeDirectory, projectParent]);

    final snapshot = await captureEnvironment();

    expect(snapshot.fields['cwd'], '~/$projectName');
    expect(snapshot.headerLines, contains('cwd=~/$projectName'));
    expect(snapshot.fields['exe'], '~/$executableName');
    expect(snapshot.headerLines, contains('exe=~/$executableName'));
    expect(snapshot.headerLines.join('\n'), isNot(contains(projectParent)));
  });
}
