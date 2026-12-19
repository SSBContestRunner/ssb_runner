import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:ssb_leaderboard_packs/src/extract_prefix.dart';

/// One entry of the bundled DXCC prefix table.
class PrefixRow {
  const new({
    required this.call,
    required this.dxccId,
    required this.continent,
    this.zones = (cqz: null, ituz: null),
  });

  final String call;
  final int dxccId;
  final String continent;
  final ({int? cqz, int? ituz}) zones;

  int? get cqz => zones.cqz;
  int? get ituz => zones.ituz;
}

/// Parses the `#dxcc-tsv v2` payload.
///
/// Mirrors `lib/dxcc/prefix_data.dart::parsePrefixRows`: comment lines start
/// with `#`, every other line is `call|adif|cont|cqz|ituz`.
List<PrefixRow> parsePrefixRows(String tsv) {
  final rows = <PrefixRow>[];
  for (final line in const LineSplitter().convert(tsv)) {
    if (line.isEmpty || line.startsWith('#')) {
      continue;
    }
    final fields = line.split('|');
    if (fields.length < 5) {
      throw FormatException('Malformed dxcc row', line);
    }
    rows.add(
      PrefixRow(
        call: fields[0],
        dxccId: int.parse(fields[1]),
        continent: fields[2],
        zones: (cqz: int.tryParse(fields[3]), ituz: int.tryParse(fields[4])),
      ),
    );
  }
  return rows;
}

/// Resolves the DXCC row for [callsign], mirroring the app lookup rules.
///
/// Exact table tokens win; a call containing `/` is looked up from the part
/// before the first slash first; otherwise the legacy `extractPrefix` walk-back
/// and finally the three-character whole-call walk-back apply.
PrefixRow? lookupCallsignPrefix(
  Map<String, PrefixRow> byCall,
  String callsign,
) {
  final whole = byCall[callsign];
  if (whole != null) {
    return whole;
  }
  final slash = callsign.indexOf('/');
  if (slash > 0) {
    final match = _lookupSlashPart(
      byCall,
      callsign.substring(0, slash),
      callsign.substring(slash + 1),
    );
    if (match != null) {
      return match;
    }
  }
  final legacy = _walkBack(byCall, extractPrefix(callsign));
  if (legacy != null) {
    return legacy;
  }
  return _walkBack(byCall, callsign, minLength: 3);
}

PrefixRow? _lookupSlashPart(
  Map<String, PrefixRow> byCall,
  String main,
  String suffix,
) {
  final exact = byCall[main];
  if (exact != null) {
    return exact;
  }
  if (!_hasDigit(main)) {
    final match = _walkBack(byCall, main);
    if (match != null) {
      return match;
    }
  }
  if (_areaDigit.hasMatch(suffix)) {
    final match = _walkBack(byCall, main);
    if (match != null) {
      return match;
    }
  }
  return _walkBack(byCall, extractPrefix(main));
}

final RegExp _areaDigit = RegExp(r'^[0-9]$');

bool _hasDigit(String value) => value.codeUnits.any((c) => c >= 48 && c <= 57);

PrefixRow? _walkBack(
  Map<String, PrefixRow> byCall,
  String prefix, {
  int minLength = 1,
}) {
  var checked = prefix;
  while (checked.length >= minLength) {
    final match = byCall[checked];
    if (match != null) {
      return match;
    }
    checked = checked.substring(0, checked.length - 1);
  }
  return null;
}

/// Pure-Dart DXCC lookup table loaded from the app's generated TSV.
class DxccTable {
  new _(this._byCall);

  factory fromTsv(String tsv) {
    final rows = parsePrefixRows(tsv);
    return DxccTable._(<String, PrefixRow>{
      for (final row in rows) row.call: row,
    });
  }

  final Map<String, PrefixRow> _byCall;

  int get rowCount => _byCall.length;

  PrefixRow? lookup(String callsign) => lookupCallsignPrefix(_byCall, callsign);
}

const String _generatedPrefixFile = 'lib/dxcc/generated/prefix_data.g.dart';

/// Reads the DXCC TSV out of `lib/dxcc/generated/prefix_data.g.dart`.
String readGeneratedDxccTsv(String repoRoot) {
  final file = File(p.join(repoRoot, _generatedPrefixFile));
  if (!file.existsSync()) {
    throw StateError('DXCC generated data not found: ${file.path}');
  }
  final source = file.readAsStringSync();
  const marker = "r'''";
  final start = source.indexOf(marker);
  if (start < 0) {
    throw const FormatException('prefix_data.g.dart has no raw TSV string');
  }
  final contentStart = start + marker.length;
  final end = source.indexOf("'''", contentStart);
  if (end < 0) {
    throw const FormatException('prefix_data.g.dart TSV is not terminated');
  }
  final tsv = source.substring(contentStart, end);
  if (!tsv.contains('#dxcc-tsv')) {
    throw const FormatException('prefix_data.g.dart TSV header is missing');
  }
  return tsv;
}

/// Loads the DXCC lookup table from the repository's generated data.
DxccTable loadDxccTable(String repoRoot) =>
    DxccTable.fromTsv(readGeneratedDxccTsv(repoRoot));
