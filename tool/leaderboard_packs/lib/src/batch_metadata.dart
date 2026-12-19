import 'package:leaderboard_core/leaderboard_core.dart';
import 'package:ssb_leaderboard_packs/src/batch_types.dart';
import 'package:ssb_leaderboard_packs/src/quality.dart';

final RegExp _hex64 = RegExp(r'^[0-9a-f]{64}$');
final RegExp _hex32 = RegExp(r'^[0-9a-f]{32}$');
final RegExp _decimal = RegExp(r'^[0-9]+$');
final RegExp _objectKeyPattern = RegExp(r'^packs/sha256/[0-9a-f]{64}$');

/// Failure raised when seed-pool metadata cannot be built safely.
class SeedPoolMetadataException implements Exception {
  const new(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'SeedPoolMetadataException($code): $message';
}

/// One `seed_pool` row ready for the narrow ingest dry-run.
class SeedPoolRow {
  const new({
    required this.seed,
    required this.poolEpoch,
    required this.stationContinent,
    required this.variantNonce,
    required this.contestId,
    required this.modeId,
    required this.difficultyId,
    required this.contentVersion,
    required this.generatorVersion,
    required this.rulesetVersion,
    required this.seedPoolVersion,
    required this.manifestVersion,
    required this.packHash,
    required this.packObjectKey,
    required this.packLength,
    required this.maxScore,
    required this.pickRank,
    required this.status,
    required this.quality,
  });

  final String seed;
  final int poolEpoch;
  final String stationContinent;
  final String variantNonce;
  final String contestId;
  final String modeId;
  final String difficultyId;
  final String contentVersion;
  final int generatorVersion;
  final int rulesetVersion;
  final int seedPoolVersion;
  final int manifestVersion;
  final String packHash;
  final String packObjectKey;
  final int packLength;
  final int maxScore;
  final int pickRank;
  final String status;
  final QualityVector quality;

  Map<String, Object?> toJson() => <String, Object?>{
    'seed': seed,
    'poolEpoch': poolEpoch,
    'stationContinent': stationContinent,
    'variantNonce': variantNonce,
    'contestId': contestId,
    'modeId': modeId,
    'difficultyId': difficultyId,
    'contentVersion': contentVersion,
    'generatorVersion': generatorVersion,
    'rulesetVersion': rulesetVersion,
    'seedPoolVersion': seedPoolVersion,
    'manifestVersion': manifestVersion,
    'packHash': packHash,
    'packObjectKey': packObjectKey,
    'packLength': packLength,
    'maxScore': maxScore,
    'pickRank': pickRank,
    'status': status,
    'quality': quality.toJson(),
  };
}

/// CSPRNG-backed unique non-empty `pick_rank` generator.
class PickRankGenerator {
  new({required this.nextUint32, this.maxAttempts = 100000});

  final int Function() nextUint32;
  final int maxAttempts;
  final Set<int> _used = <int>{};

  Set<int> get used => Set.unmodifiable(_used);

  /// Draws a unique positive 31-bit integer. Duplicates and zero are retried.
  int next() {
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      final value = nextUint32() & 0x7FFFFFFF;
      if (value == 0) {
        continue;
      }
      if (_used.add(value)) {
        return value;
      }
    }
    throw StateError('Could not draw a unique non-empty pick_rank');
  }
}

/// Builds `seed_pool` rows for every accepted variant.
///
/// Pack-hash conflicts against [historyPackHashes] or within the batch fail
/// loudly; `pick_rank` values are drawn from [pickRankGenerator] so every row
/// receives a unique CSPRNG-shuffled non-empty rank.
List<SeedPoolRow> buildSeedPoolRows({
  required List<AcceptedVariant> accepted,
  required int poolEpoch,
  required int manifestVersion,
  required PickRankGenerator pickRankGenerator,
  Set<String> historyPackHashes = const <String>{},
}) {
  final seenPackHashes = <String>{};
  final seenSeedContinents = <String>{};
  final seenNonces = <String>{};
  final rows = <SeedPoolRow>[];
  for (final variant in accepted) {
    final pack = variant.pack;
    if (historyPackHashes.contains(pack.packHash) ||
        !seenPackHashes.add(pack.packHash)) {
      throw SeedPoolMetadataException(
        'pack_hash_conflict',
        'packHash ${pack.packHash} conflicts with history or the batch',
      );
    }
    // One candidate seed legitimately yields six continent variants; the same
    // seed may not be reused for the same continent inside one batch.
    if (!seenSeedContinents.add('${variant.seed}|${pack.stationContinent}')) {
      throw SeedPoolMetadataException(
        'seed_conflict',
        'seed ${variant.seed} is reused for ${pack.stationContinent}',
      );
    }
    if (!seenNonces.add(variant.variantNonce)) {
      throw SeedPoolMetadataException(
        'nonce_conflict',
        'variantNonce ${variant.variantNonce} is reused',
      );
    }
    final pickRank = pickRankGenerator.next();
    rows.add(
      SeedPoolRow(
        seed: variant.seed,
        poolEpoch: poolEpoch,
        stationContinent: pack.stationContinent,
        variantNonce: pack.variantNonce,
        contestId: pack.contestId,
        modeId: pack.modeId,
        difficultyId: pack.difficultyId,
        contentVersion: pack.contentVersion,
        generatorVersion: pack.generatorVersion,
        rulesetVersion: pack.rulesetVersion,
        seedPoolVersion: pack.seedPoolVersion,
        manifestVersion: manifestVersion,
        packHash: pack.packHash,
        packObjectKey: pack.objectKey,
        packLength: pack.packLength,
        maxScore: pack.maxScore,
        pickRank: pickRank,
        status: 'available',
        quality: variant.quality,
      ),
    );
  }
  return rows;
}

class SeedPoolValidationIssue {
  const new({required this.code, required this.message, this.rowIndex});

  final String code;
  final String message;
  final int? rowIndex;

  Map<String, Object?> toJson() => <String, Object?>{
    'code': code,
    'message': message,
    if (rowIndex != null) 'rowIndex': rowIndex,
  };
}

class SeedPoolValidationResult {
  const new({
    required this.valid,
    required this.issues,
    required this.rowCount,
    required this.continentCounts,
    required this.uniquePickRankCount,
    required this.uniquePackHashCount,
  });

  final bool valid;
  final List<SeedPoolValidationIssue> issues;
  final int rowCount;
  final Map<String, int> continentCounts;
  final int uniquePickRankCount;
  final int uniquePackHashCount;

  Map<String, Object?> toJson() => <String, Object?>{
    'valid': valid,
    'rowCount': rowCount,
    'continentCounts': continentCounts,
    'uniquePickRankCount': uniquePickRankCount,
    'uniquePackHashCount': uniquePackHashCount,
    'issues': <Object?>[for (final issue in issues) issue.toJson()],
  };
}

/// Validates the dry-run rows the narrow ingest endpoint will consume.
///
/// Checks required fields, formats, unique non-empty `pick_rank`, unique
/// `packHash` with no history conflict and complete six-continent coverage.
SeedPoolValidationResult validateSeedPoolDryRunRows(
  List<Object?> rawRows, {
  Set<String> historyPackHashes = const <String>{},
  bool requireAllContinents = true,
}) {
  final issues = <SeedPoolValidationIssue>[];
  final pickRanks = <int>{};
  final packHashes = <String>{};
  final nonces = <String>{};
  final seedContinents = <String>{};
  final continentCounts = <String, int>{
    for (final continent in kContinentCodes) continent: 0,
  };
  var uniquePickRanks = 0;
  for (var index = 0; index < rawRows.length; index++) {
    final raw = rawRows[index];
    if (raw is! Map<String, Object?>) {
      issues.add(
        SeedPoolValidationIssue(
          code: 'invalid_row',
          message: 'row is not an object',
          rowIndex: index,
        ),
      );
      continue;
    }
    void requireString(String field) {
      final value = raw[field];
      if (value is! String || value.isEmpty) {
        issues.add(
          SeedPoolValidationIssue(
            code: 'invalid_field',
            message: '$field must be a non-empty string',
            rowIndex: index,
          ),
        );
      }
    }

    int? requireInt(String field, {int minimum = 0}) {
      final value = raw[field];
      if (value is! int || value < minimum) {
        issues.add(
          SeedPoolValidationIssue(
            code: 'invalid_field',
            message: '$field must be an integer >= $minimum',
            rowIndex: index,
          ),
        );
        return null;
      }
      return value;
    }

    const <String>[
      'seed',
      'stationContinent',
      'variantNonce',
      'contestId',
      'modeId',
      'difficultyId',
      'contentVersion',
      'packHash',
      'packObjectKey',
      'status',
    ].forEach(requireString);
    final poolEpoch = requireInt('poolEpoch', minimum: 1);
    final generatorVersion = requireInt('generatorVersion', minimum: 1);
    final rulesetVersion = requireInt('rulesetVersion', minimum: 1);
    final seedPoolVersion = requireInt('seedPoolVersion', minimum: 1);
    final manifestVersion = requireInt('manifestVersion', minimum: 1);
    final packLength = requireInt('packLength', minimum: 1);
    final maxScore = requireInt('maxScore');
    if (poolEpoch == null ||
        generatorVersion == null ||
        rulesetVersion == null ||
        seedPoolVersion == null ||
        manifestVersion == null ||
        packLength == null ||
        maxScore == null) {
      // Already reported above.
    }
    final seed = raw['seed'];
    if (seed is String && !_decimal.hasMatch(seed)) {
      issues.add(
        SeedPoolValidationIssue(
          code: 'invalid_field',
          message: 'seed must be a decimal string',
          rowIndex: index,
        ),
      );
    }
    final continent = raw['stationContinent'];
    if (seed is String && continent is String) {
      if (!seedContinents.add('$seed|$continent')) {
        issues.add(
          SeedPoolValidationIssue(
            code: 'duplicate_seed_continent',
            message: 'seed $seed appears more than once for $continent',
            rowIndex: index,
          ),
        );
      }
    }
    if (continent is String) {
      if (!isContinentCode(continent)) {
        issues.add(
          SeedPoolValidationIssue(
            code: 'invalid_continent',
            message: 'stationContinent $continent is invalid',
            rowIndex: index,
          ),
        );
      } else {
        continentCounts[continent] = (continentCounts[continent] ?? 0) + 1;
      }
    }
    final nonce = raw['variantNonce'];
    if (nonce is String) {
      if (!_hex32.hasMatch(nonce)) {
        issues.add(
          SeedPoolValidationIssue(
            code: 'invalid_field',
            message: 'variantNonce must be 32 lower-case hex characters',
            rowIndex: index,
          ),
        );
      } else if (!nonces.add(nonce)) {
        issues.add(
          SeedPoolValidationIssue(
            code: 'duplicate_variant_nonce',
            message: 'variantNonce $nonce appears more than once',
            rowIndex: index,
          ),
        );
      }
    }
    final packHash = raw['packHash'];
    if (packHash is String) {
      if (!_hex64.hasMatch(packHash)) {
        issues.add(
          SeedPoolValidationIssue(
            code: 'invalid_field',
            message: 'packHash must be 64 lower-case hex characters',
            rowIndex: index,
          ),
        );
      } else {
        if (!packHashes.add(packHash)) {
          issues.add(
            SeedPoolValidationIssue(
              code: 'duplicate_pack_hash',
              message: 'packHash $packHash appears more than once',
              rowIndex: index,
            ),
          );
        }
        if (historyPackHashes.contains(packHash)) {
          issues.add(
            SeedPoolValidationIssue(
              code: 'history_pack_hash_conflict',
              message: 'packHash $packHash already exists in history',
              rowIndex: index,
            ),
          );
        }
      }
    }
    final objectKey = raw['packObjectKey'];
    if (objectKey is String && !_objectKeyPattern.hasMatch(objectKey)) {
      issues.add(
        SeedPoolValidationIssue(
          code: 'invalid_field',
          message: 'packObjectKey has an invalid format',
          rowIndex: index,
        ),
      );
    }
    final status = raw['status'];
    if (status is String && status != 'available') {
      issues.add(
        SeedPoolValidationIssue(
          code: 'invalid_field',
          message: 'dry-run rows must start as available',
          rowIndex: index,
        ),
      );
    }
    final quality = raw['quality'];
    if (quality is! Map<String, Object?>) {
      issues.add(
        SeedPoolValidationIssue(
          code: 'invalid_field',
          message: 'quality vector is missing',
          rowIndex: index,
        ),
      );
    }
    final pickRank = raw['pickRank'];
    if (pickRank == null) {
      issues.add(
        SeedPoolValidationIssue(
          code: 'missing_pick_rank',
          message: 'pickRank is missing',
          rowIndex: index,
        ),
      );
    } else if (pickRank is! int || pickRank <= 0) {
      issues.add(
        SeedPoolValidationIssue(
          code: 'invalid_pick_rank',
          message: 'pickRank must be a positive integer',
          rowIndex: index,
        ),
      );
    } else if (!pickRanks.add(pickRank)) {
      issues.add(
        SeedPoolValidationIssue(
          code: 'duplicate_pick_rank',
          message: 'pickRank $pickRank appears more than once',
          rowIndex: index,
        ),
      );
    } else {
      uniquePickRanks++;
    }
  }
  if (rawRows.isEmpty) {
    issues.add(
      const SeedPoolValidationIssue(
        code: 'empty_batch',
        message: 'dry-run batch has no rows',
      ),
    );
  }
  if (requireAllContinents) {
    for (final continent in kContinentCodes) {
      if ((continentCounts[continent] ?? 0) == 0) {
        issues.add(
          SeedPoolValidationIssue(
            code: 'missing_continent',
            message: 'batch has no seed_pool row for $continent',
          ),
        );
      }
    }
  }
  return SeedPoolValidationResult(
    valid: issues.isEmpty,
    issues: List.unmodifiable(issues),
    rowCount: rawRows.length,
    continentCounts: Map.unmodifiable(continentCounts),
    uniquePickRankCount: uniquePickRanks,
    uniquePackHashCount: packHashes.length,
  );
}

/// Validates typed rows by round-tripping through their JSON form.
SeedPoolValidationResult validateSeedPoolDryRun(
  List<SeedPoolRow> rows, {
  Set<String> historyPackHashes = const <String>{},
  bool requireAllContinents = true,
}) {
  return validateSeedPoolDryRunRows(
    <Object?>[for (final row in rows) row.toJson()],
    historyPackHashes: historyPackHashes,
    requireAllContinents: requireAllContinents,
  );
}
