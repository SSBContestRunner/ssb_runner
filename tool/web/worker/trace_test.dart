import 'package:stack_trace/stack_trace.dart';

void main() {
  for (final line in [
    'f@https://example.org/a.js:1:2',
    r'.VW.call$0("a b")@https://example.org/b.js:560',
    'https://example.org/c.js:12:',
    '\n[native code]\nf@a.js:2:3\n',
    'anonymous/<@https://example.org/a.js line 2 > eval:3:4',
  ]) {
    assert(
      Trace.parse(line).toString() == Trace.parseFirefox(line).toString(),
      line,
    );
  }
  const v8 = 'Error\n    at f (https://example.org/a.js:1:2)';
  assert(Trace.parse(v8).toString() == Trace.parseV8(v8).toString(), v8);
  assert(
    Trace.parse('unknown').toString() == Trace.parseVM('unknown').toString(),
    'unknown fallback',
  );
  assert(Trace.parse('').frames.isEmpty, 'empty input');
}
