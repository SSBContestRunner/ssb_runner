import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/common/normalize_callsign.dart';

/// Accent used by incoming stations.
///
/// `auto` keeps the DXCC-based mapping; every other value pins incoming audio
/// to one accent for targeted listening practice.
enum IncomingAccent {
  auto('auto', 'Auto', null),
  us('us', 'US', 'US'),
  uk('uk', 'UK', 'UK'),
  japan('jp', 'Japan', 'JP'),
  russia('ru', 'Russia', 'RU'),
  india('in', 'India / SEA', 'IN'),
  // Appended at the end: the share and challenge payloads encode the accent by
  // its position in `values`, so inserting it anywhere else would break the
  // existing links.
  china('cn', 'China', 'CN');

  new(this.id, this.label, this.assetDir);

  final String id;
  final String label;

  /// Voice directory this accent reads from; null means "follow the DXCC".
  final String? assetDir;

  static IncomingAccent fromId(String? id) =>
      values.firstWhere((it) => it.id == id, orElse: () => auto);
}

/// DXCC entity IDs that map to a non-US incoming accent.
///
/// This is the complete whitelist; every entity outside it, every unknown ID
/// and every failed lookup falls back to US. The table describes the product's
/// existing voice packs, not a guess about a country's language or continent,
/// so new coverage is added entity by entity with its own test sample.
const Map<int, String> _dxccAccents = <int, String>{
  // Japan: Japan, Minami-Tori-Shima, Ogasawara.
  339: 'JP',
  177: 'JP',
  192: 'JP',

  // Russian: European Russia, Kaliningrad, Asiatic Russia.
  54: 'RU',
  126: 'RU',
  15: 'RU',

  // British English: England, Scotland, Wales, Northern Ireland.
  223: 'UK',
  279: 'UK',
  294: 'UK',
  265: 'UK',
  // Isle of Man, Jersey, Guernsey.
  114: 'UK',
  122: 'UK',
  106: 'UK',

  // India / Sea: India, Andaman and Nicobar, Lakshadweep.
  324: 'IN',
  11: 'IN',
  142: 'IN',
  // Thailand, Vietnam, West/East Malaysia, Singapore, Indonesia.
  387: 'IN',
  293: 'IN',
  299: 'IN',
  46: 'IN',
  381: 'IN',
  327: 'IN',
  // Philippines, Brunei, East Timor, Cambodia, Laos, Myanmar.
  375: 'IN',
  345: 'IN',
  511: 'IN',
  312: 'IN',
  143: 'IN',
  309: 'IN',

  // Chinese: China, Hong Kong, Macau, Taiwan.
  318: 'CN',
  321: 'CN',
  152: 'CN',
  386: 'CN',
};

/// Resolves the voice directory for a session. Built when the session starts,
/// so a settings change mid-run cannot alter playback.
class AccentPolicy {
  const new(this.accent);

  final IncomingAccent accent;

  /// The operator's own audio always uses the neutral `Global` voice; only
  /// incoming stations honour the fixed accent.
  String resolve({required bool isMe, required int dxccId}) {
    if (isMe) return myAudioAccentDir;
    return accent.assetDir ?? accentForDxccId(dxccId);
  }

  /// The incoming accent for [dxccId], defaulting to US for anything the voice
  /// packs do not cover.
  static String accentForDxccId(int dxccId) => _dxccAccents[dxccId] ?? 'US';
}

/// Resolves and memoises incoming-station accents for one run.
///
/// Automatic mode queries the DXCC entity through the injected lookup at most
/// once per distinct non-empty caller per round. A pinned accent and a caller
/// already resolved both return without a lookup, and an empty callsign
/// resolves to US without touching the prefix table.
class AccentResolver {
  new({required this.policy, required this.lookupDxccId});

  final AccentPolicy policy;
  final int Function(String callsign) lookupDxccId;

  /// Accent chosen for each normalized caller in the current round.
  final Map<String, String> _known = <String, String>{};

  /// Starts a new question. The previous round's decisions are dropped, so its
  /// callsigns are resolved again against the same immutable policy.
  void beginRound() => _known.clear();

  /// Accent already chosen for [callsign] this round, or null when unknown.
  String? peek(String callsign) => _known[normalizeCallsign(callsign)];

  /// Resolves one incoming caller, following the short-circuit order: pinned
  /// accent first, then the round's memo, then an empty-callsign default, and
  /// only then one DXCC lookup.
  String resolveIncoming(String callsign) {
    final pinned = policy.accent.assetDir;
    if (pinned != null) return pinned;

    final key = normalizeCallsign(callsign);
    final cached = _known[key];
    if (cached != null) return cached;

    final accent = key.isEmpty
        ? 'US'
        : AccentPolicy.accentForDxccId(lookupDxccId(key));
    _known[key] = accent;
    return accent;
  }

  /// Resolves a batch in caller order, reusing this round's decision for every
  /// callsign already resolved. A pinned accent resolves the whole batch
  /// without any lookup.
  Map<String, String> resolveAll(List<String> callsigns) {
    if (callsigns.isEmpty) return const <String, String>{};

    final pinned = policy.accent.assetDir;
    final resolved = <String, String>{};
    for (final callsign in callsigns) {
      final key = normalizeCallsign(callsign);
      resolved[key] = pinned ?? resolveIncoming(key);
    }
    return resolved;
  }
}
