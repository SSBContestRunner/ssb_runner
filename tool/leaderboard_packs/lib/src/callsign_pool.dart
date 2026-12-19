import 'dart:convert';
import 'dart:io';

import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:path/path.dart' as p;
import 'package:ssb_leaderboard_packs/src/extract_prefix.dart';
import 'package:ssb_leaderboard_packs/src/prefix_table.dart';

const String _callsignsRelativePath = 'assets/callsign/callsigns.txt';

/// Indexed callsign pool split by continent with DXCC lookups.
class PoolIndex {
  new({
    required Map<String, List<PoolEntry>> entriesByContinent,
    required Map<String, int> dxccIdByCallsign,
  }) : entriesByContinent = Map.unmodifiable(<String, List<PoolEntry>>{
         for (final continent in kContinentCodes)
           continent: List<PoolEntry>.unmodifiable(
             entriesByContinent[continent] ?? const <PoolEntry>[],
           ),
       }),
       dxccIdByCallsign = Map.unmodifiable(dxccIdByCallsign) {
    final flat = <PoolEntry>[];
    for (final continent in kContinentCodes) {
      flat.addAll(this.entriesByContinent[continent]!);
    }
    _allEntries = List.unmodifiable(flat);
    _countsByContinent = Map.unmodifiable(<String, int>{
      for (final continent in kContinentCodes)
        continent: this.entriesByContinent[continent]!.length,
    });
  }

  final Map<String, List<PoolEntry>> entriesByContinent;
  final Map<String, int> dxccIdByCallsign;

  late final List<PoolEntry> _allEntries;
  late final Map<String, int> _countsByContinent;

  /// All pool entries in fixed continent order.
  List<PoolEntry> get allEntries => _allEntries;

  /// Per-continent pool sizes (the selection weights).
  Map<String, int> get countsByContinent => _countsByContinent;

  int get totalCount => _allEntries.length;

  int countFor(String continent) => _countsByContinent[continent] ?? 0;

  int? dxccIdFor(String callsign) => dxccIdByCallsign[callsign];

  /// Distinguishes the same entry list from the generator's pool input.
  List<PoolEntry> toPoolEntries() => _allEntries;
}

final Map<String, PoolIndex> _cache = <String, PoolIndex>{};

/// Loads `assets/callsign/callsigns.txt` and resolves continent/prefix/DXCC
/// with the pure-Dart mirror of the app's prefix logic.
///
/// Every line must already be normalized truth; malformed, duplicate or
/// unmatched callsigns fail loudly instead of being silently dropped.
PoolIndex loadPoolIndex(String repoRoot) {
  final cached = _cache[repoRoot];
  if (cached != null) {
    return cached;
  }
  final index = _buildPoolIndex(repoRoot);
  _cache[repoRoot] = index;
  return index;
}

void clearPoolIndexCache() => _cache.clear();

PoolIndex _buildPoolIndex(String repoRoot) {
  final file = File(p.join(repoRoot, _callsignsRelativePath));
  if (!file.existsSync()) {
    throw StateError('Callsign pool not found: ${file.path}');
  }
  final table = loadDxccTable(repoRoot);
  final entriesByContinent = <String, List<PoolEntry>>{
    for (final continent in kContinentCodes) continent: <PoolEntry>[],
  };
  final dxccIdByCallsign = <String, int>{};
  final seen = <String>{};
  var lineNumber = 0;
  for (final rawLine in const LineSplitter().convert(file.readAsStringSync())) {
    lineNumber++;
    if (rawLine.isEmpty) {
      continue;
    }
    final callsign = rawLine;
    final normalized = normalizeCallsign(callsign);
    if (normalized == null || normalized != callsign) {
      throw FormatException(
        'callsigns.txt line $lineNumber is not normalized truth: '
        '"$callsign"',
      );
    }
    if (!seen.add(callsign)) {
      throw FormatException(
        'callsigns.txt line $lineNumber duplicates $callsign',
      );
    }
    final prefix = extractPrefix(callsign);
    if (prefix.isEmpty) {
      throw FormatException(
        'callsigns.txt line $lineNumber has no WPX prefix: $callsign',
      );
    }
    final row = table.lookup(callsign);
    if (row == null) {
      throw FormatException(
        'callsigns.txt line $lineNumber has no DXCC row: $callsign',
      );
    }
    if (!isContinentCode(row.continent)) {
      throw FormatException(
        'callsigns.txt line $lineNumber has invalid continent '
        '${row.continent}: $callsign',
      );
    }
    dxccIdByCallsign[callsign] = row.dxccId;
    entriesByContinent[row.continent]!.add(
      PoolEntry(callsign: callsign, prefix: prefix, continent: row.continent),
    );
  }
  for (final list in entriesByContinent.values) {
    list.sort((a, b) => a.callsign.compareTo(b.callsign));
  }
  if (seen.isEmpty) {
    throw StateError('Callsign pool is empty: ${file.path}');
  }
  return PoolIndex(
    entriesByContinent: entriesByContinent,
    dxccIdByCallsign: dxccIdByCallsign,
  );
}
