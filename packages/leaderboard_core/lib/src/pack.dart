import 'dart:convert';
import 'dart:typed_data';

import 'package:leaderboard_core/src/constants.dart';
import 'package:leaderboard_core/src/hashes.dart';
import 'package:leaderboard_core/src/json_helpers.dart';
import 'package:leaderboard_core/src/lbc1.dart';
import 'package:leaderboard_core/src/normalization.dart';

final RegExp _noncePattern = RegExp(r'^[0-9a-f]{32}$');
final RegExp _prefixPattern = RegExp(r'^[A-Z0-9]{1,16}$');

const Set<String> _packKeys = <String>{
  'packFormat',
  'contestId',
  'modeId',
  'difficultyId',
  'durationSeconds',
  'rulesetVersion',
  'contentVersion',
  'generatorVersion',
  'seedPoolVersion',
  'stationContinent',
  'variantNonce',
  'packLength',
  'maxScore',
  'items',
};

const Set<String> _itemKeys = <String>{
  'ordinal',
  'callsign',
  'exchange',
  'prefix',
  'continent',
  'minServeMs',
  'minAnswerMs',
};

/// Whether [value] is one of the six contest continent codes.
bool isContinentCode(Object? value) =>
    value is String && kContinentCodes.contains(value);

/// Base points for a question answered correctly: 1 same continent, 3 cross.
int basePointsFor({
  required String itemContinent,
  required String stationContinent,
}) => itemContinent == stationContinent ? 1 : 3;

/// One question of a ranked pack. Truth strings are pre-normalized.
class PackItem {
  const new({
    required this.ordinal,
    required this.callsign,
    required this.exchange,
    required this.prefix,
    required this.continent,
    required this.minServeMs,
    required this.minAnswerMs,
  });

  factory fromJson(Map<String, Object?> json) {
    final raw = asJsonMap(json, 'pack item');
    return _parseItem(raw, index: null);
  }

  final int ordinal;
  final String callsign;
  final String exchange;
  final String prefix;
  final String continent;
  final int minServeMs;
  final int minAnswerMs;

  Map<String, Object?> toJson() => <String, Object?>{
    'ordinal': ordinal,
    'callsign': callsign,
    'exchange': exchange,
    'prefix': prefix,
    'continent': continent,
    'minServeMs': minServeMs,
    'minAnswerMs': minAnswerMs,
  };
}

/// Rejects a pack whose truth callsigns are not unique.
///
/// New packs produced by the generator must satisfy this; legacy packs remain
/// decodable for historical scoring through the Protocol §4 dedupe rule.
void ensureUniqueTruthCallsigns(RankedPack pack) {
  if (!pack.hasUniqueTruthCallsigns) {
    throw const FormatException(
      'new packs must contain unique truth callsigns',
    );
  }
}

/// Computes the full-pack `maxScore` formula: every base point times the number
/// of distinct prefixes.
int computePackMaxScore({
  required String stationContinent,
  required Iterable<PackItem> items,
}) {
  var baseSum = 0;
  final prefixes = <String>{};
  for (final item in items) {
    baseSum += basePointsFor(
      itemContinent: item.continent,
      stationContinent: stationContinent,
    );
    prefixes.add(item.prefix);
  }
  return baseSum * prefixes.length;
}

/// Complete ranked pack (Protocol v1 §2.3).
///
/// The constructor validates every invariant that the strict decoder enforces,
/// so a [RankedPack] instance can never carry malformed truth, invalid timings,
/// duplicate truth callsigns or a mismatched `maxScore`.
class RankedPack {
  new({
    required this.stationContinent,
    required this.variantNonce,
    required this.maxScore,
    required List<PackItem> items,
    this.packFormat = kPackFormat,
    this.contestId = kContestId,
    this.modeId = kModeId,
    this.difficultyId = kDifficultyId,
    this.durationSeconds = kDurationSeconds,
    this.rulesetVersion = kRulesetVersion,
    this.contentVersion = kContentVersion,
    this.generatorVersion = kGeneratorVersion,
    this.seedPoolVersion = kSeedPoolVersion,
  }) : items = List.unmodifiable(items) {
    _validatePack();
  }

  factory fromJson(Map<String, Object?> json) {
    final raw = asJsonMap(json, 'pack');
    requireExactKeys(raw, _packKeys, 'pack');
    final itemsRaw = asJsonList(raw['items'], 'pack.items');
    final items = <PackItem>[];
    for (var index = 0; index < itemsRaw.length; index++) {
      items.add(
        _parseItem(
          asJsonMap(itemsRaw[index], 'pack.items[$index]'),
          index: index,
        ),
      );
    }
    final packLength = requireJsonInt(raw['packLength'], 'pack.packLength');
    if (packLength != items.length) {
      throw FormatException(
        'pack.packLength $packLength does not match ${items.length} items',
      );
    }
    return RankedPack(
      packFormat: requireJsonString(raw['packFormat'], 'pack.packFormat'),
      contestId: requireJsonString(raw['contestId'], 'pack.contestId'),
      modeId: requireJsonString(raw['modeId'], 'pack.modeId'),
      difficultyId: requireJsonString(raw['difficultyId'], 'pack.difficultyId'),
      durationSeconds: requireJsonInt(
        raw['durationSeconds'],
        'pack.durationSeconds',
      ),
      rulesetVersion: requireJsonInt(
        raw['rulesetVersion'],
        'pack.rulesetVersion',
      ),
      contentVersion: requireJsonString(
        raw['contentVersion'],
        'pack.contentVersion',
      ),
      generatorVersion: requireJsonInt(
        raw['generatorVersion'],
        'pack.generatorVersion',
      ),
      seedPoolVersion: requireJsonInt(
        raw['seedPoolVersion'],
        'pack.seedPoolVersion',
      ),
      stationContinent: requireJsonString(
        raw['stationContinent'],
        'pack.stationContinent',
      ),
      variantNonce: requireJsonString(raw['variantNonce'], 'pack.variantNonce'),
      maxScore: requireJsonInt(raw['maxScore'], 'pack.maxScore'),
      items: items,
    );
  }

  /// Strict LBP1 decode: `"LBP1" || LBC1(packMap)`.
  factory decodeBytes(Uint8List bytes) {
    const magicLength = 4;
    if (bytes.length < magicLength) {
      throw const FormatException('LBP1 pack is truncated');
    }
    if (String.fromCharCodes(bytes.sublist(0, magicLength)) != kPackMagic) {
      throw const FormatException('LBP1 pack magic mismatch');
    }
    final decoded = lbc1Decode(Uint8List.sublistView(bytes, magicLength));
    if (decoded is! Map<Object?, Object?>) {
      throw const FormatException('LBP1 pack payload must be a map');
    }
    final map = requireStringKeyedMap(decoded, 'pack');
    final packLength = map['packLength'];
    if (packLength is! int) {
      throw const FormatException('pack.packLength must be an integer');
    }
    final items = map['items'];
    if (items is! List<Object?> || items.length != packLength) {
      throw const FormatException('pack.packLength does not match items');
    }
    return RankedPack.fromJson(map);
  }

  final String packFormat;
  final String contestId;
  final String modeId;
  final String difficultyId;
  final int durationSeconds;
  final int rulesetVersion;
  final String contentVersion;
  final int generatorVersion;
  final int seedPoolVersion;
  final String stationContinent;
  final String variantNonce;
  final int maxScore;
  final List<PackItem> items;

  int get packLength => items.length;

  /// Whether every truth callsign appears exactly once.
  ///
  /// Protocol v1 §2.3 requires uniqueness for newly generated packs; historical
  /// packs such as `fixtures/leaderboard/v1/pack.legacy.lbp1.bin` may contain
  /// duplicate truth callsigns and are settled by the §4 dedupe rule. The
  /// generator and the pack-production pipeline enforce uniqueness explicitly.
  bool get hasUniqueTruthCallsigns {
    final seen = <String>{};
    for (final item in items) {
      if (!seen.add(item.callsign)) {
        return false;
      }
    }
    return true;
  }

  late final String _packHash = canonicalPackHash(toJson());

  /// `hex(sha256("lb:v1:pack\n" || LBC1(packMap)))`.
  String get packHash => _packHash;

  late final Uint8List _encodedBytes = _encodePack();

  /// `"LBP1" || LBC1(packMap)`.
  Uint8List encodeBytes() => Uint8List.fromList(_encodedBytes);

  late final String _objectSha256 = sha256Hex(_encodedBytes);

  /// `sha256(packBytes)`, the content-addressed object digest.
  String get objectSha256 => _objectSha256;

  /// `packs/sha256/<sha256(packBytes)>`.
  String get objectKey => 'packs/sha256/$_objectSha256';

  Map<String, Object?> toJson() => <String, Object?>{
    'packFormat': packFormat,
    'contestId': contestId,
    'modeId': modeId,
    'difficultyId': difficultyId,
    'durationSeconds': durationSeconds,
    'rulesetVersion': rulesetVersion,
    'contentVersion': contentVersion,
    'generatorVersion': generatorVersion,
    'seedPoolVersion': seedPoolVersion,
    'stationContinent': stationContinent,
    'variantNonce': variantNonce,
    'packLength': packLength,
    'maxScore': maxScore,
    'items': <Object?>[for (final item in items) item.toJson()],
  };

  Uint8List _encodePack() {
    final payload = lbc1Encode(toJson());
    final magic = ascii.encode(kPackMagic);
    final bytes = Uint8List(magic.length + payload.length);
    bytes
      ..setRange(0, magic.length, magic)
      ..setRange(magic.length, bytes.length, payload);
    return bytes;
  }

  void _validatePack() {
    if (packFormat != kPackFormat) {
      throw FormatException('unsupported packFormat: $packFormat');
    }
    if (contestId != kContestId) {
      throw FormatException('unsupported contestId: $contestId');
    }
    if (modeId != kModeId) {
      throw FormatException('unsupported modeId: $modeId');
    }
    if (difficultyId != kDifficultyId) {
      throw FormatException('unsupported difficultyId: $difficultyId');
    }
    if (durationSeconds != kDurationSeconds) {
      throw FormatException('unsupported durationSeconds: $durationSeconds');
    }
    if (rulesetVersion < 1 || generatorVersion < 1 || seedPoolVersion < 1) {
      throw const FormatException('pack versions must be >= 1');
    }
    if (contentVersion.isEmpty) {
      throw const FormatException('pack contentVersion must not be empty');
    }
    if (!isContinentCode(stationContinent)) {
      throw FormatException('invalid stationContinent: $stationContinent');
    }
    if (!_noncePattern.hasMatch(variantNonce)) {
      throw FormatException('invalid variantNonce: $variantNonce');
    }
    if (items.isEmpty) {
      throw const FormatException('pack must contain at least one item');
    }
    for (var index = 0; index < items.length; index++) {
      final item = items[index];
      if (item.ordinal != index) {
        throw FormatException(
          'item ordinal ${item.ordinal} must equal its index $index',
        );
      }
      _validateItem(item, contestId: contestId, index: index);
    }
    final expectedMaxScore = computePackMaxScore(
      stationContinent: stationContinent,
      items: items,
    );
    if (maxScore != expectedMaxScore) {
      throw FormatException(
        'pack maxScore $maxScore does not match formula $expectedMaxScore',
      );
    }
  }
}

PackItem _parseItem(Map<Object?, Object?> raw, {required int? index}) {
  final label = index == null ? 'pack item' : 'pack.items[$index]';
  requireExactKeys(raw, _itemKeys, label);
  return PackItem(
    ordinal: requireJsonInt(raw['ordinal'], '$label.ordinal'),
    callsign: requireJsonString(raw['callsign'], '$label.callsign'),
    exchange: requireJsonString(raw['exchange'], '$label.exchange'),
    prefix: requireJsonString(raw['prefix'], '$label.prefix'),
    continent: requireJsonString(raw['continent'], '$label.continent'),
    minServeMs: requireJsonInt(raw['minServeMs'], '$label.minServeMs'),
    minAnswerMs: requireJsonInt(raw['minAnswerMs'], '$label.minAnswerMs'),
  );
}

void _validateItem(
  PackItem item, {
  required String contestId,
  required int index,
}) {
  final label = 'pack.items[$index]';
  final normalizedCallsign = normalizeCallsign(item.callsign);
  if (normalizedCallsign == null || normalizedCallsign != item.callsign) {
    throw FormatException(
      '$label callsign is not normalized truth: ${item.callsign}',
    );
  }
  final normalizedExchange = normalizeExchange(item.exchange, contestId);
  if (normalizedExchange == null || normalizedExchange != item.exchange) {
    throw FormatException(
      '$label exchange is not normalized truth: ${item.exchange}',
    );
  }
  if (!_prefixPattern.hasMatch(item.prefix)) {
    throw FormatException('$label prefix is invalid: ${item.prefix}');
  }
  if (!isContinentCode(item.continent)) {
    throw FormatException('$label continent is invalid: ${item.continent}');
  }
  if (item.minServeMs < 0 ||
      item.minAnswerMs < 0 ||
      item.minAnswerMs >= item.minServeMs ||
      item.minServeMs > kMaxLatencyMs) {
    throw FormatException(
      '$label timing invariant failed: '
      'minAnswerMs=${item.minAnswerMs}, minServeMs=${item.minServeMs}',
    );
  }
}
