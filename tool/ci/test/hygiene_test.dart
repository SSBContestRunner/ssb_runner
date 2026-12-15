import 'package:glob/glob.dart';
import 'package:ssb_ci/src/static/hygiene.dart';
import 'package:test/test.dart';

import 'support.dart';

HygienePolicy _policy() => HygienePolicy(
  requireTodoIssue: true,
  banCommentedOutCode: true,
  banPositionalBoolParams: true,
  banExplicitDynamic: true,
  banMirrors: true,
);

void main() {
  group('hygiene', () {
    test('flags loose TODOs, positional bools and dynamic', () async {
      final index = await indexFor({
        'lib/a.dart': '''
// TODO fix this later
void f(bool flag, dynamic value) {}
''',
      });
      final result = checkHygiene(
        index: index,
        scope: [Glob('lib/**')],
        policy: _policy(),
      );
      final messages = result.findings.map((finding) => finding.message).join();
      expect(messages, contains('TODO'));
      expect(messages, contains('Positional `bool`'));
      expect(messages, contains('dynamic'));
    });

    test('flags commented-out code', () async {
      final index = await indexFor({
        'lib/a.dart':
            '// int old = 1;\n'
            '// int other = 2;\n'
            'void f() {}',
      });
      final result = checkHygiene(
        index: index,
        scope: [Glob('lib/**')],
        policy: _policy(),
      );
      expect(
        result.findings.map((finding) => finding.message).join(),
        contains('Commented-out code'),
      );
    });
  });
}
