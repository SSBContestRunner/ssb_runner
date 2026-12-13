void main() {
  for (final n in [100, 1000, 10000, 100000]) {
    for (final valid in [true, false]) {
      final input = 'foo${"(a b)" * n}@file.js:1:${valid ? "2" : "x"}';
      for (var trial = 0; trial < 3; trial++) {
        visits = 0;
        final watch = Stopwatch()..start();
        assert(_hasBrowserFrame(input) == valid);
        assert(visits == input.length);
        print('valid=$valid visits=$visits us=${watch.elapsedMicroseconds}');
      }
    }
  }
}
