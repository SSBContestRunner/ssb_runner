import 'dart:io';

/// Generates `lib/src/nfkc_ascii_table.g.dart` from the frozen NFKC fixture.
///
/// Usage (from `packages/leaderboard_core`):
/// `dart run tool/generate_nfkc_table.dart`
///
/// The fixture `fixtures/leaderboard/v1/nfkc_ascii.tsv` lists every non-ASCII
/// Unicode code point whose NFKC form is ASCII-only, one
/// `hex_code_point<TAB>escaped_ascii_result` pair per line. A literal backslash
/// is escaped as a doubled backslash in the TSV; the generated Dart file embeds
/// the table verbatim as a raw triple-quoted string and the normalizer parses
/// it once lazily. The TypeScript side uses
/// `String.prototype.normalize('NFKC')` and the shared golden vectors lock both
/// implementations together.
void main(List<String> args) {
  final packageRoot = _findPackageRoot();
  final repoRoot = packageRoot.parent.parent;
  final input = File('${repoRoot.path}/fixtures/leaderboard/v1/nfkc_ascii.tsv');
  final output = File('${packageRoot.path}/lib/src/nfkc_ascii_table.g.dart');
  if (!input.existsSync()) {
    stderr.writeln('NFKC fixture not found: ${input.path}');
    exit(66);
  }

  final rows = <String>[];
  for (final line in input.readAsLinesSync()) {
    if (line.isEmpty || line.startsWith('#')) {
      continue;
    }
    final tab = line.indexOf('\t');
    if (tab <= 0) {
      throw FormatException('Malformed NFKC row: $line');
    }
    final codePoint = int.parse(line.substring(0, tab), radix: 16);
    if (codePoint < 0x80) {
      throw FormatException('NFKC row repeats an ASCII code point: $line');
    }
    rows.add(line);
  }

  final text = rows.join('\n');
  if (text.contains("'''")) {
    throw const FormatException(
      'NFKC fixture cannot be embedded in a raw triple-quoted string',
    );
  }
  final buffer = StringBuffer()
    ..writeln('// GENERATED CODE - DO NOT MODIFY BY HAND.')
    ..writeln('// Regenerate: dart run tool/generate_nfkc_table.dart')
    ..writeln('// Source: fixtures/leaderboard/v1/nfkc_ascii.tsv')
    ..writeln('//')
    ..writeln('// Single-code-point NFKC mappings whose result is ASCII-only,')
    ..writeln('// stored as the original hex<TAB>escaped-ASCII rows.')
    ..writeln("const String kNfkcAsciiTableTsv = r'''")
    ..writeln(text)
    ..writeln("''';");
  output.parent.createSync(recursive: true);
  output.writeAsStringSync(buffer.toString());
  stdout.writeln('wrote ${rows.length} NFKC entries to ${output.path}');
}

Directory _findPackageRoot() {
  var current = Directory.current.absolute;
  while (true) {
    if (File('${current.path}/pubspec.yaml').existsSync() &&
        current.path.endsWith('leaderboard_core')) {
      return current;
    }
    final parent = current.parent;
    if (parent.path == current.path) {
      throw StateError('Run this script from inside packages/leaderboard_core');
    }
    current = parent;
  }
}
