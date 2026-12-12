import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// Fonts are shipped subsetted (see tool/build_fonts.py). The Latin face is
/// always bundled; the CJK face is split per language and loaded on demand, so
/// an English UI never downloads CJK glyphs. This test fails when a new string
/// leaves the subset it belongs to, or when the union of the shipped subsets no
/// longer covers every character the UI can render.
void main() {
  final cmaps = {
    for (final path in _fontFiles())
      path: _readCmap(File(path).readAsBytesSync()),
  };
  final latin = cmaps[_iosevka]!;

  test('Iosevka covers printable ASCII', () {
    final ascii = {for (var c = 0x20; c <= 0x7e; c++) c};
    expect(
      ascii.difference(latin),
      isEmpty,
      reason: 'Iosevka subset is missing ASCII characters',
    );
  });

  test('Iosevka Bold matches Regular ASCII and symbol coverage', () {
    final boldFile = File(_iosevkaBold);
    expect(boldFile.existsSync(), isTrue, reason: 'Missing $_iosevkaBold');
    final bold = cmaps[_iosevkaBold]!;
    expect(
      bold,
      equals(latin),
      reason: 'Iosevka Bold cmap must match Iosevka Regular cmap',
    );
  });

  test('the union of the shipped subsets covers every UI character', () {
    final inventory = _uiCharacters();
    final shipped = <int>{for (final cmap in cmaps.values) ...cmap};
    final uncovered = inventory.difference(shipped).toList()..sort();
    expect(
      uncovered,
      isEmpty,
      reason:
          'No bundled font covers these characters, so they will fall back '
          'to a platform font: ${_describe(uncovered.toSet())}. '
          'Regenerate the subsets with tool/build_fonts.py.',
    );
  });

  for (final language in _languages) {
    test('the ${language.id} subset covers its ARB and shared UI text', () {
      final required = _sharedDartCharacters()
        ..addAll(_arbCharacters(language.arbFiles));
      for (final weight in _weights) {
        final path = _languageFont(language.id, weight);
        final covered = <int>{
          ..._readCmap(File(path).readAsBytesSync()),
          ...latin,
        };
        final missing = required.difference(covered).toList()..sort();
        expect(
          missing,
          isEmpty,
          reason:
              '${language.id}/$weight misses: '
              '${_describe(missing.toSet())}. '
              'Regenerate the subsets with tool/build_fonts.py.',
        );
      }
    });
  }
}

class _Language {
  const new(this.id, this.arbFiles);

  final String id;
  final List<String> arbFiles;
}

const _languages = [
  _Language('ja', ['app_ja.arb']),
  _Language('zhHans', ['app_zh.arb', 'app_zh_Hans.arb']),
  _Language('zhHant', ['app_zh_Hant.arb']),
];

const _weights = ['Regular', 'Medium', 'Bold'];

const _iosevka = 'fonts/Iosevka-Regular-sub.ttf';
const _iosevkaBold = 'fonts/Iosevka-Bold-sub.ttf';

String _languageFont(String language, String weight) =>
    'fonts/noto/NotoSansSC-$language-$weight-sub.otf';

List<String> _fontFiles() => [
  _iosevka,
  _iosevkaBold,
  for (final language in _languages)
    for (final weight in _weights) _languageFont(language.id, weight),
];

/// Every character the UI can ask the text engine to render.
///
/// Whole Dart files are scanned instead of parsed string literals: a few extra
/// characters from comments cost a couple of hundred bytes, while a missed
/// literal costs a rendering defect on Windows.
Set<int> _uiCharacters() {
  final chars = <int>{for (var c = 0x20; c <= 0x7e; c++) c};

  for (final entity in Directory('lib/l10n').listSync()) {
    if (entity is File && entity.path.endsWith('.arb')) {
      _collectStrings(jsonDecode(entity.readAsStringSync()), chars);
    }
  }
  for (final entity in Directory('lib').listSync(recursive: true)) {
    if (entity is File && entity.path.endsWith('.dart')) {
      chars.addAll(entity.readAsStringSync().runes.where((r) => r > 0x7f));
    }
  }
  chars.removeWhere((c) => c < 0x20 || (c >= 0x7f && c <= 0x9f));
  return chars;
}

/// Non-ASCII characters in app code, excluding the localization layer.
///
/// The per-language ARBs are added separately; including generated l10n files
/// here would put every language into every subset.
Set<int> _sharedDartCharacters() {
  final chars = <int>{};
  for (final entity in Directory('lib').listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) {
      continue;
    }
    if (entity.path.startsWith('lib/l10n/')) {
      continue;
    }
    chars.addAll(entity.readAsStringSync().runes.where((r) => r > 0x7f));
  }
  chars.removeWhere((c) => c < 0x20 || (c >= 0x7f && c <= 0x9f));
  return chars;
}

Set<int> _arbCharacters(List<String> fileNames) {
  final chars = <int>{};
  for (final name in fileNames) {
    final file = File('lib/l10n/$name');
    _collectStrings(jsonDecode(file.readAsStringSync()), chars);
  }
  chars.removeWhere((c) => c < 0x20 || (c >= 0x7f && c <= 0x9f));
  return chars;
}

void _collectStrings(Object? node, Set<int> chars) {
  switch (node) {
    case final String value:
      chars.addAll(value.runes);
    case final Map<Object?, Object?> map:
      for (final value in map.values) {
        _collectStrings(value, chars);
      }
    case final List<Object?> list:
      for (final value in list) {
        _collectStrings(value, chars);
      }
  }
}

String _describe(Set<int> codepoints) {
  final sorted = codepoints.toList()..sort();
  return sorted
      .map(
        (c) =>
            '${String.fromCharCode(c)} (U+${c.toRadixString(16).toUpperCase().padLeft(4, '0')})',
      )
      .join(', ');
}

/// Minimal SFNT cmap reader (formats 4 and 12), enough to check coverage
/// without pulling a font parsing dependency into the project.
Set<int> _readCmap(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final numTables = data.getUint16(4);
  int? cmapOffset;
  for (var i = 0; i < numTables; i++) {
    final record = 12 + i * 16;
    final tag = String.fromCharCodes(bytes.sublist(record, record + 4));
    if (tag == 'cmap') {
      cmapOffset = data.getUint32(record + 8);
      break;
    }
  }
  if (cmapOffset == null) {
    throw StateError('Font has no cmap table');
  }

  final result = <int>{};
  final subtableCount = data.getUint16(cmapOffset + 2);
  for (var i = 0; i < subtableCount; i++) {
    final record = cmapOffset + 4 + i * 8;
    final platformId = data.getUint16(record);
    final encodingId = data.getUint16(record + 2);
    final isUnicode =
        platformId == 0 ||
        (platformId == 3 && (encodingId == 1 || encodingId == 10));
    if (!isUnicode) continue;

    final subtable = cmapOffset + data.getUint32(record + 4);
    switch (data.getUint16(subtable)) {
      case 4:
        _readFormat4(data, subtable, result);
      case 12:
        _readFormat12(data, subtable, result);
    }
  }
  return result;
}

void _readFormat4(ByteData data, int offset, Set<int> out) {
  final segCount = data.getUint16(offset + 6) ~/ 2;
  final endCodes = offset + 14;
  final startCodes = endCodes + segCount * 2 + 2;
  final deltas = startCodes + segCount * 2;
  final rangeOffsets = deltas + segCount * 2;

  for (var i = 0; i < segCount; i++) {
    final end = data.getUint16(endCodes + i * 2);
    final start = data.getUint16(startCodes + i * 2);
    if (start == 0xffff) continue;
    final delta = data.getUint16(deltas + i * 2);
    final rangeOffset = data.getUint16(rangeOffsets + i * 2);

    for (var c = start; c <= end; c++) {
      final int glyph;
      if (rangeOffset == 0) {
        glyph = (c + delta) & 0xffff;
      } else {
        final address = rangeOffsets + i * 2 + rangeOffset + (c - start) * 2;
        final raw = data.getUint16(address);
        if (raw == 0) continue;
        glyph = (raw + delta) & 0xffff;
      }
      if (glyph != 0) out.add(c);
    }
  }
}

void _readFormat12(ByteData data, int offset, Set<int> out) {
  final groups = data.getUint32(offset + 12);
  for (var i = 0; i < groups; i++) {
    final group = offset + 16 + i * 12;
    final start = data.getUint32(group);
    final end = data.getUint32(group + 4);
    for (var c = start; c <= end; c++) {
      out.add(c);
    }
  }
}
