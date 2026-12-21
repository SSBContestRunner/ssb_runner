import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/logging/redaction.dart';

/// Registers [candidates] for one test and clears them afterwards so the
/// process-wide cache never leaks into another test.
void _withHomeCandidates(List<String> candidates) {
  configureHomeCandidates(candidates);
  addTearDown(() => configureHomeCandidates(const <String>[]));
}

void main() {
  test('replaces a registered home candidate in POSIX and Windows form', () {
    _withHomeCandidates(<String>[r'D:\work\ssb']);

    // Forward-slash spelling goes through the normalised candidate.
    expect(redactPath('D:/work/ssb/log/latest.log'), '~/log/latest.log');
    // Backslash spelling goes through the raw candidate.
    expect(redactPath(r'D:\work\ssb\log\latest.log'), r'~\log\latest.log');
  });

  test('drops empty candidates instead of shredding unrelated text', () {
    _withHomeCandidates(<String>['', '/tmp/ssb-home']);

    // A retained empty candidate would inject a tilde between every character.
    expect(redactText('nothing to redact here'), 'nothing to redact here');
    expect(redactPath('/tmp/ssb-home/app'), '~/app');
  });

  test('keeps empty input untouched', () {
    expect(redactPath(''), '');
    expect(redactText(''), '');
  });

  test('redacts every occurrence in free text', () {
    expect(
      redactText('exe=/Users/alice/app cwd=/Users/bob/work'),
      'exe=~/app cwd=~/work',
    );
    expect(
      redactText(r'left C:\Users\carol\a right C:\Users\dave\b'),
      r'left ~\a right ~\b',
    );
  });

  test('redactPath only rewrites the first path prefix', () {
    // Reported paths are single prefixes, so later occurrences are kept.
    expect(
      redactPath('/Users/alice/app and /Users/bob/other'),
      '~/app and /Users/bob/other',
    );
  });
}
