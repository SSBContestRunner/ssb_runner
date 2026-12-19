import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_runner/common/extract_prefix.dart';
import 'package:ssb_runner/dxcc/dxcc_manager.dart';

/// Builds the deterministic ranked pool entries from the bundled callsigns.
///
/// Each entry carries the normalized callsign, its WPX prefix (the same
/// helper the local score calculator uses) and the DXCC continent. Entries
/// whose continent or prefix cannot be resolved are skipped rather than
/// guessed, so the client pack never diverges from the offline generator.
class RankedPoolBuilder {
  const new({required this.continentOf, required this.prefixOf});

  factory fromDxcc({required DxccManager dxcc}) => RankedPoolBuilder(
    continentOf: dxcc.findCallSignContinent,
    prefixOf: extractPrefix,
  );

  final String Function(String callsign) continentOf;
  final String Function(String callsign) prefixOf;

  List<PoolEntry> build(Iterable<String> callsigns) {
    final entries = <PoolEntry>[];
    final seen = <String>{};
    for (final raw in callsigns) {
      final entry = _entry(raw);
      if (entry == null || !seen.add(entry.callsign)) continue;
      entries.add(entry);
    }
    return entries;
  }

  PoolEntry? _entry(String raw) {
    final callsign = normalizeCallsign(raw);
    if (callsign == null) return null;
    final continent = continentOf(callsign);
    if (!isContinentCode(continent)) return null;
    final prefix = prefixOf(callsign);
    if (prefix.isEmpty || !_prefixPattern.hasMatch(prefix)) return null;
    return PoolEntry(callsign: callsign, prefix: prefix, continent: continent);
  }
}

final RegExp _prefixPattern = RegExp(r'^[A-Z0-9]{1,16}$');
