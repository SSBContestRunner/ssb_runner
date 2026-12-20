import 'dart:math' as math;

import 'package:ssb_runner/audio/noise_bed.dart' show noiseBedReferenceRms;
import 'package:ssb_runner/audio/pcm_level.dart' show referenceSpeechRms;
import 'package:ssb_runner/training/difficulty/difficulty_resolved_types.dart';
import 'package:ssb_runner/training/difficulty/difficulty_types.dart';

const String _pileupModeId = 'pileup';

/// Resolves one validated config for [modeId].
///
/// Throws [ArgumentError] when [config] is invalid; persisted values go
/// through [resolveSelectionDifficulty] instead, which falls back safely.
ResolvedDifficulty resolveDifficulty(
  DifficultyConfig config, {
  required String modeId,
  bool custom = false,
}) {
  final issue = validateDifficultyConfig(config);
  if (issue != null) {
    throw ArgumentError.value(config, 'config', 'invalid config: $issue');
  }
  return _resolveValid(config, modeId, custom: custom);
}

/// Resolves the operator's persisted selection, falling back to the default
/// official preset when the selected configuration is unusable.
ResolvedDifficulty resolveSelectionDifficulty(
  DifficultySelection selection,
  String modeId,
) {
  final custom = selection.isCustom && selection.slot != null;
  final config = selection.activeConfig;
  if (!isValidDifficultyConfig(config)) {
    return resolveDifficulty(
      DifficultyPresetRegistry.defaultConfig,
      modeId: modeId,
    );
  }
  return resolveDifficulty(config, modeId: modeId, custom: custom);
}

/// Re-resolves a stored snapshot and accepts it only when its recomputed
/// training fingerprint matches the stored one.
ResolvedDifficulty? restoreSnapshotDifficulty(
  DifficultySnapshot snapshot, {
  required String modeId,
  required bool custom,
}) {
  if (!isValidDifficultyConfig(snapshot.config)) return null;
  final resolved = resolveDifficulty(
    snapshot.config,
    modeId: modeId,
    custom: custom,
  );
  return resolved.trainingFingerprint == snapshot.fingerprint ? resolved : null;
}

/// Restores the difficulty of a recorded or shared session.
///
/// Official ids keep working without a snapshot. A custom session requires a
/// valid matching snapshot, and a snapshot attached to an official id must
/// agree with that preset's baseline configuration.
ResolvedDifficulty? restoreSessionDifficulty({
  required String difficultyId,
  required String modeId,
  DifficultySnapshot? snapshot,
}) {
  if (difficultyId == DifficultyPresetRegistry.customId) {
    return _restoreCustomSession(modeId: modeId, snapshot: snapshot);
  }
  final preset = _presetFor(difficultyId);
  if (preset == null) return null;
  return _restoreOfficialSession(
    preset,
    difficultyId: difficultyId,
    modeId: modeId,
    snapshot: snapshot,
  );
}

DifficultyPreset? _presetFor(String difficultyId) =>
    DifficultyPresetRegistry.presetForId(difficultyId);

ResolvedDifficulty? _restoreCustomSession({
  required String modeId,
  DifficultySnapshot? snapshot,
}) {
  if (snapshot == null) return null;
  final restored = restoreSnapshotDifficulty(
    snapshot,
    modeId: modeId,
    custom: true,
  );
  return restored != null && restored.identity.isCustom ? restored : null;
}

ResolvedDifficulty? _restoreOfficialSession(
  DifficultyPreset preset, {
  required String difficultyId,
  required String modeId,
  DifficultySnapshot? snapshot,
}) {
  if (snapshot == null) {
    return resolveDifficulty(preset.config, modeId: modeId);
  }
  final restored = restoreSnapshotDifficulty(
    snapshot,
    modeId: modeId,
    custom: false,
  );
  if (restored == null || restored.identity.presetId != difficultyId) {
    return null;
  }
  return restored.config == preset.config ? restored : null;
}

ResolvedDifficulty _resolveValid(
  DifficultyConfig config,
  String modeId, {
  required bool custom,
}) {
  final identity = DifficultyIdentity(
    presetId: custom
        ? DifficultyPresetRegistry.customId
        : config.sourcePresetId,
    sourcePresetId: config.sourcePresetId,
    isCustom: custom,
  );
  // Official baseline presets keep the legacy shared random streams so their
  // audio and v1 share links stay bit-compatible with earlier releases; new
  // custom configurations use the independent per-source streams.
  final randomStreams = custom
      ? DifficultyVersions.randomStreams
      : DifficultyVersions.legacyRandomStreams;
  return ResolvedDifficulty(
    identity: identity,
    fingerprints: DifficultyFingerprints(
      training: trainingFingerprintFor(
        config,
        modeId,
        randomStreams: randomStreams,
      ),
      bed: bedFingerprintFor(config, randomStreams: randomStreams),
      presetVersion: DifficultyPresetRegistry.versionForId(
        config.sourcePresetId,
      ),
      randomStreams: randomStreams,
    ),
    audio: _resolveAudio(config, modeId),
    config: config,
  );
}

ResolvedAudio _resolveAudio(DifficultyConfig config, String modeId) {
  final environment = _resolveEnvironment(config);
  return ResolvedAudio(
    incoming: _resolveVoice(config.incoming),
    noise: _resolveNoise(config, environment, modeId),
    environment: environment,
    pileup: _resolvePileup(config.pileup, modeId),
  );
}

ResolvedVoice _resolveVoice(DifficultyIncoming incoming) {
  final signal = incoming.signal;
  final offset = signal.carrierOffset;
  final variation = signal.signalVariation;
  final variationDb = DifficultyMapping.variationDb[variation.tier]!;
  return ResolvedVoice(
    playbackRate: incoming.voice.speedPercent / 100.0,
    processorDrive:
        DifficultyMapping.compressionDrive[incoming.voice.compression]!,
    stageHints: incoming.stageHints,
    station: ResolvedStation(
      carrierOffsetMaxHz: offset.enabled
          ? DifficultyMapping.carrierOffsetHz[offset.tier]!
          : 0,
      gainMinDb: variation.enabled ? variationDb.min : 0,
      gainMaxDb: variation.enabled ? variationDb.max : 0,
    ),
  );
}

ResolvedNoise _resolveNoise(
  DifficultyConfig config,
  ResolvedEnvironment environment,
  String modeId,
) {
  final incoming = config.incoming;
  final snr = incoming.noise.targetSnrDb.toDouble();
  final total = referenceSpeechRms * math.pow(10, -snr / 20).toDouble();
  const offset = DifficultyMapping.snrClipOffsetDb;
  final bothClip = referenceSpeechRms * math.pow(10, -(snr + offset) / 20);
  final bothBed = math.sqrt(math.max(0.0, total * total - bothClip * bothClip));
  final hiss = incoming.noise.receiverHiss;
  final relief = modeId == _pileupModeId
      ? DifficultyMapping.pileupClipReliefDb
      : 0.0;
  final clipDb = hiss ? snr + offset + relief : snr + relief;
  return ResolvedNoise(
    targetSnrDb: snr,
    hissEnabled: hiss,
    clip: ResolvedClipNoise(
      enabled: incoming.noise.inSignalNoise,
      relativeDb: clipDb,
    ),
    environment: ResolvedEnvironmentMix(
      gain: bothBed / noiseBedReferenceRms,
      active: hiss || environment.anyEnabled,
    ),
  );
}

ResolvedEnvironment _resolveEnvironment(DifficultyConfig config) {
  final env = config.environment;
  final qsb = config.incoming.signal.qsb;
  final qrn = env.qrn;
  final qrm = env.qrm;
  final adjacent = env.adjacent;
  final station = adjacent.station;
  final qsbTable = DifficultyMapping.qsb[qsb.tier]!;
  final qrnTable = DifficultyMapping.qrn[qrn.tier]!;
  return ResolvedEnvironment(
    qsb: qsb.enabled
        ? ResolvedQsb(depth: qsbTable.depth, rate: qsbTable.rate)
        : null,
    qrn: qrn.enabled ? ResolvedQrn(db: qrnTable.db, rate: qrnTable.rate) : null,
    qrm: ResolvedQrm(
      beatWhistleDb: _layerDb(qrm.beatWhistle, DifficultyMapping.beatWhistleDb),
      cwDb: _layerDb(qrm.cw, DifficultyMapping.cwDb),
      rttyDb: _layerDb(qrm.rtty, DifficultyMapping.rttyDb),
      offsetSpeechDb: _layerDb(
        qrm.offsetSpeech,
        DifficultyMapping.offsetSpeechDb,
      ),
    ),
    adjacent: station.enabled
        ? ResolvedAdjacent(
            stationDb: DifficultyMapping.adjacentLevelDb[station.tier]!,
            leakDb: _layerDb(adjacent.leak, DifficultyMapping.adjacentLeakDb),
            splatterDb: _layerDb(
              adjacent.splatter,
              DifficultyMapping.adjacentSplatterDb,
            ),
          )
        : null,
  );
}

double? _layerDb(DifficultyEffect effect, Map<DifficultyTier, double> table) =>
    effect.enabled ? table[effect.tier] : null;

ResolvedPileup? _resolvePileup(DifficultyPileup pileup, String modeId) {
  if (modeId != _pileupModeId) return null;
  final layout = pileup.layout;
  final separation = pileup.separation;
  final interferers = layout.stations - 1;
  final volume = separation.volume;
  final gains = volume.enabled
      ? DifficultyMapping.separationGains[volume.tier]!.take(interferers)
      : List<double>.filled(interferers, 1);
  final timing = PileupTimingConfig(
    overlap: layout.overlap,
    range: PileupGapRange(
      minMs: layout.overlap.minGapMs,
      maxMs: layout.overlap.maxGapMs,
    ),
    letterGapSamples: (layout.letterGapMs * DifficultyMapping.samplesPerMs)
        .round(),
    algorithmVersion: DifficultyVersions.timingAlgorithm,
  );
  return ResolvedPileup(
    mix: ResolvedPileupMix(
      stations: layout.stations,
      separation: ResolvedSeparation(
        gains: List<double>.unmodifiable(gains),
        headroom: volume.enabled
            ? DifficultyMapping.separationHeadroom[volume.tier]!
            : 1,
      ),
      spread: ResolvedPileupSpread(
        speedSpread:
            _layerDb(separation.speed, DifficultyMapping.speedSpread) ?? 0,
        timbreDb:
            _layerDb(separation.timbre, DifficultyMapping.timbreSpreadDb) ?? 0,
        frequencyOffsetHz: _frequencyOffset(separation.frequency),
      ),
      competitorSnrDb: layout.weakestSnrDb.toDouble(),
    ),
    timing: timing,
  );
}

int _frequencyOffset(DifficultyEffect effect) => effect.enabled
    ? DifficultyMapping.frequencyOffsetHz[effect.tier]!.round()
    : 0;
