import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/training/difficulty/difficulty_codec.dart';
import 'package:ssb_runner/training/difficulty/difficulty_edit.dart';
import 'package:ssb_runner/training/difficulty/difficulty_effect.dart';
import 'package:ssb_runner/training/difficulty/difficulty_effect_edit.dart';
import 'package:ssb_runner/training/difficulty/difficulty_pileup.dart';
import 'package:ssb_runner/training/difficulty/difficulty_planning.dart';
import 'package:ssb_runner/training/difficulty/difficulty_presets.dart';
import 'package:ssb_runner/training/difficulty/difficulty_record.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolver.dart';
import 'package:ssb_runner/training/difficulty/difficulty_selection.dart';
import 'package:ssb_runner/training/difficulty/difficulty_snapshot.dart';
import 'package:ssb_runner/training/pending_challenge.dart';
import 'package:ssb_runner/training/pending_replay.dart';
import 'package:ssb_runner/training/session_review.dart';
import 'package:ssb_runner/training/training_run_result.dart';
import 'package:ssb_runner/training/training_session.dart';

void main() {
  const standard = DifficultyPresetRegistry.standardConfig;

  group('difficulty edits', () {
    test('speed, SNR, pile-up values clamp to the mapping range', () {
      expect(editSpeedPercent(standard, 10).incoming.voice.speedPercent, 80);
      expect(editSpeedPercent(standard, 400).incoming.voice.speedPercent, 130);
      expect(editTargetSnrDb(standard, -99).incoming.noise.targetSnrDb, 0);
      expect(editTargetSnrDb(standard, 99).incoming.noise.targetSnrDb, 30);
      expect(editStations(standard, 1).pileup.layout.stations, 2);
      expect(editStations(standard, 9).pileup.layout.stations, 4);
      expect(editWeakestSnrDb(standard, -99).pileup.layout.weakestSnrDb, 6);
      expect(editWeakestSnrDb(standard, 99).pileup.layout.weakestSnrDb, 30);
    });

    test('boolean and tier edits update only their own field', () {
      final noHiss = editReceiverHiss(standard, enabled: false);
      expect(noHiss.incoming.noise.receiverHiss, isFalse);
      expect(noHiss.incoming.noise.inSignalNoise, isTrue);
      expect(
        editInSignalNoise(
          standard,
          enabled: false,
        ).incoming.noise.inSignalNoise,
        isFalse,
      );
      final weak = editCompression(standard, DifficultyTier.weak);
      expect(weak.incoming.voice.compression, DifficultyTier.weak);
      expect(
        editStageHints(standard, enabled: true).incoming.stageHints,
        isTrue,
      );
      final high = editOverlap(standard, PileupOverlap.high);
      expect(high.pileup.layout.overlap, PileupOverlap.high);
    });

    test('every effect id reads and replaces its own record', () {
      const tiers = {
        DifficultyEffectId.qsb: DifficultyTier.medium,
        DifficultyEffectId.offset: DifficultyTier.medium,
        DifficultyEffectId.variation: DifficultyTier.medium,
        DifficultyEffectId.qrn: DifficultyTier.medium,
        DifficultyEffectId.whistle: DifficultyTier.medium,
        DifficultyEffectId.cw: DifficultyTier.medium,
        DifficultyEffectId.rtty: DifficultyTier.weak,
        DifficultyEffectId.speech: DifficultyTier.medium,
        DifficultyEffectId.adjacent: DifficultyTier.medium,
        DifficultyEffectId.leak: DifficultyTier.medium,
        DifficultyEffectId.splatter: DifficultyTier.medium,
        DifficultyEffectId.volume: DifficultyTier.medium,
        DifficultyEffectId.pace: DifficultyTier.medium,
        DifficultyEffectId.tone: DifficultyTier.medium,
        DifficultyEffectId.frequency: DifficultyTier.medium,
      };
      for (final id in DifficultyEffectId.values) {
        final original = effectOf(standard, id);
        final edited = editEffect(
          standard,
          id,
          enabled: !original.enabled,
          tier: DifficultyTier.strong,
        );
        final updated = effectOf(edited, id);
        expect(updated.enabled, !original.enabled, reason: id.name);
        expect(updated.tier, DifficultyTier.strong, reason: id.name);
        // Editing only the tier keeps the previous switch value.
        final tierOnly = editEffect(standard, id, tier: DifficultyTier.weak);
        expect(effectOf(tierOnly, id).enabled, original.enabled);
        expect(effectOf(tierOnly, id).tier, DifficultyTier.weak);
        // Editing only the switch keeps the previous tier value.
        final enabledOnly = editEffect(standard, id, enabled: original.enabled);
        expect(effectOf(enabledOnly, id).tier, original.tier);
        expect(effectOf(standard, id).tier, tiers[id], reason: id.name);
      }
      expect(DifficultyEffectId.leak.isAdjacentChild, isTrue);
      expect(DifficultyEffectId.splatter.isAdjacentChild, isTrue);
      expect(DifficultyEffectId.adjacent.isAdjacentChild, isFalse);
    });

    test('adjacent children only sound while their parent is on', () {
      var config = editEffect(
        standard,
        DifficultyEffectId.leak,
        enabled: true,
        tier: DifficultyTier.strong,
      );
      expect(isEffectActive(config, DifficultyEffectId.leak), isTrue);
      config = editEffect(config, DifficultyEffectId.splatter, enabled: true);
      expect(isEffectActive(config, DifficultyEffectId.splatter), isTrue);
      config = editEffect(config, DifficultyEffectId.adjacent, enabled: false);
      expect(isEffectActive(config, DifficultyEffectId.leak), isFalse);
      expect(isEffectActive(config, DifficultyEffectId.splatter), isFalse);
      expect(isEffectActive(config, DifficultyEffectId.adjacent), isFalse);
    });

    test('clear interference keeps speed, layout, separation and hints', () {
      final cleared = clearInterference(standard);
      expect(cleared.incoming.noise.receiverHiss, isFalse);
      expect(cleared.incoming.noise.inSignalNoise, isFalse);
      for (final id in interferenceEffectIds) {
        expect(effectOf(cleared, id).enabled, isFalse, reason: id.name);
      }
      for (final id in DifficultyEffectId.values) {
        if (!interferenceEffectIds.contains(id)) {
          expect(
            effectOf(cleared, id),
            effectOf(standard, id),
            reason: id.name,
          );
        }
      }
      expect(
        cleared.incoming.voice.speedPercent,
        standard.incoming.voice.speedPercent,
      );
      expect(
        cleared.incoming.voice.compression,
        standard.incoming.voice.compression,
      );
      expect(cleared.pileup.layout.stations, standard.pileup.layout.stations);
      expect(cleared.pileup.layout.overlap, standard.pileup.layout.overlap);
      expect(
        cleared.pileup.layout.letterGapMs,
        standard.pileup.layout.letterGapMs,
      );
      expect(
        cleared.pileup.layout.weakestSnrDb,
        standard.pileup.layout.weakestSnrDb,
      );
      expect(cleared.pileup.separation, standard.pileup.separation);
      expect(cleared.incoming.stageHints, standard.incoming.stageHints);
    });

    test('reset restores the source preset and falls back to standard', () {
      final edited = editCompression(standard, DifficultyTier.strong);
      expect(resetToSourcePreset(edited), standard);
      final unknownSource = standard.copyWith(sourcePresetId: 'unknown');
      expect(
        resetToSourcePreset(unknownSource),
        DifficultyPresetRegistry.defaultConfig,
      );
    });
  });

  group('difficulty selection and stored records', () {
    test('selection keeps its slot while switching presets', () {
      const custom = DifficultySelection.custom(standard);
      expect(custom.basisId, 'standard');
      expect(
        custom.withSlot(null).presetId,
        DifficultyPresetRegistry.defaultId,
      );
      expect(custom.withSlot(standard).slot, standard);
      final switched = custom.selectPreset('advanced');
      expect(switched.presetId, 'advanced');
      expect(switched.slot, standard);
      expect(
        const DifficultySelection.preset('advanced').selectCustom().slot,
        DifficultyPresetRegistry.defaultConfig,
      );
      expect(const DifficultySelection.preset('advanced').basisId, 'advanced');
      expect(
        const DifficultySelection.preset('advanced'),
        const DifficultySelection.preset('advanced'),
      );
      expect(
        const DifficultySelection.preset('advanced').hashCode,
        const DifficultySelection.preset('advanced').hashCode,
      );
      expect(
        const DifficultySelection.preset('missing').activeConfig,
        DifficultyPresetRegistry.defaultConfig,
      );
    });

    test('an invalid custom slot resolves to the default preset', () {
      final invalid = standard.copyWith(
        incoming: standard.incoming.copyWith(
          noise: standard.incoming.noise.copyWith(targetSnrDb: 999),
        ),
      );
      final resolved = resolveSelectionDifficulty(
        DifficultySelection.custom(invalid),
        'run',
      );
      expect(resolved.identity.presetId, DifficultyPresetRegistry.defaultId);
      expect(resolved.config, DifficultyPresetRegistry.defaultConfig);
    });

    test('stored records cover legacy, corrupt, future and valid data', () {
      expect(
        readStoredDifficultySelection(
          null,
          legacyId: 'advanced',
        ).selection.presetId,
        'advanced',
      );
      expect(
        readStoredDifficultySelection(
          null,
          legacyId: 'nope',
        ).selection.presetId,
        'standard',
      );
      expect(readStoredDifficultySelection('').selection.presetId, 'standard');
      final corruptJson = readStoredDifficultySelection('{oops');
      expect(corruptJson.issue, DifficultyRecordIssue.corrupt);
      expect(corruptJson.selection.presetId, 'standard');
      final corruptShape = readStoredDifficultySelection('[]');
      expect(corruptShape.issue, DifficultyRecordIssue.corrupt);
      final future = readStoredDifficultySelection('{"v": 999}');
      expect(future.issue, DifficultyRecordIssue.futureVersion);
      expect(future.selection.presetId, 'standard');
      final corruptVersion = readStoredDifficultySelection('{"v": 1}');
      expect(corruptVersion.issue, DifficultyRecordIssue.corrupt);
      final validRaw = jsonEncode(
        encodeDifficultySelection(const DifficultySelection.preset('advanced')),
      );
      final valid = readStoredDifficultySelection(validRaw);
      expect(valid.issue, DifficultyRecordIssue.none);
      expect(valid.selection.presetId, 'advanced');
    });
  });

  group('next difficulty planning', () {
    final customResolved = resolveDifficulty(
      standard,
      modeId: 'run',
      custom: true,
    );
    final customSnapshot = DifficultySnapshot.capture(customResolved);

    test('a valid challenge wins and reports its identity', () {
      final challenge = PendingChallenge(
        session: const TrainingSession(
          contestId: 'CQ-WPX',
          contestName: 'CQ WPX',
          modeId: 'run',
          difficultyId: 'custom',
        ).withSnapshot(customSnapshot),
        setup: const TrainingSetup(
          seeds: TrainingSeeds(questionSeed: 1, audioSeed: 2),
          durationMinutes: 5,
        ),
        target: const ChallengeTarget(
          result: TrainingRunScore(score: 10, qsoCount: 1, correctCount: 1),
          effectiveDurationSeconds: 60,
          challengerCallsign: 'BA4YYY',
        ),
        armedAtUtc: DateTime.utc(2026),
      );
      final planned = planNextDifficulty(
        selection: const DifficultySelection.preset('beginner'),
        modeId: 'run',
        challenge: challenge,
      );
      expect(planned.source, DifficultyPlanSource.challenge);
      expect(planned.identityId, 'custom');
      expect(planned.fingerprint, customSnapshot.fingerprint);
      expect(planned.isCustom, isTrue);
    });

    test('an invalid challenge falls back to settings before a replay', () {
      final challenge = PendingChallenge(
        session: const TrainingSession(
          contestId: 'CQ-WPX',
          contestName: 'CQ WPX',
          modeId: 'run',
          difficultyId: 'custom',
        ),
        setup: const TrainingSetup(
          seeds: TrainingSeeds(questionSeed: 1, audioSeed: 2),
          durationMinutes: 5,
        ),
        target: const ChallengeTarget(
          result: TrainingRunScore(score: 10, qsoCount: 1, correctCount: 1),
          effectiveDurationSeconds: 60,
          challengerCallsign: 'BA4YYY',
        ),
        armedAtUtc: DateTime.utc(2026),
      );
      final planned = planNextDifficulty(
        selection: const DifficultySelection.preset('beginner'),
        modeId: 'run',
        challenge: challenge,
      );
      expect(planned.source, DifficultyPlanSource.settings);
      expect(planned.identityId, 'beginner');
      expect(planned.isCustom, isFalse);
    });

    test('a valid replay beats settings while an unknown one falls back', () {
      final replay = PendingReplay(
        runId: 'run-1',
        session: const TrainingSession(
          contestId: 'CQ-WPX',
          contestName: 'CQ WPX',
          modeId: 'run',
          difficultyId: 'custom',
        ).withSnapshot(customSnapshot),
        seeds: const TrainingSeeds(questionSeed: 3, audioSeed: 4),
        armedAtUtc: DateTime.utc(2026),
      );
      final planned = planNextDifficulty(
        selection: const DifficultySelection.preset('beginner'),
        modeId: 'run',
        replay: replay,
      );
      expect(planned.source, DifficultyPlanSource.replay);
      expect(planned.identityId, 'custom');
      expect(planned.fingerprint, customSnapshot.fingerprint);
      expect(planned.isCustom, isTrue);

      final invalid = PendingReplay(
        runId: 'run-2',
        session: const TrainingSession(
          contestId: 'CQ-WPX',
          contestName: 'CQ WPX',
          modeId: 'run',
          difficultyId: 'bogus',
        ),
        seeds: const TrainingSeeds(questionSeed: 3, audioSeed: 4),
        armedAtUtc: DateTime.utc(2026),
      );
      final fallback = planNextDifficulty(
        selection: const DifficultySelection.preset('advanced'),
        modeId: 'run',
        replay: invalid,
      );
      expect(fallback.source, DifficultyPlanSource.settings);
      expect(fallback.identityId, 'advanced');
    });
  });
}
