import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ssb_runner/audio/noise_bed.dart' show noiseBedReferenceRms;
import 'package:ssb_runner/audio/pcm_level.dart' show referenceSpeechRms;
import 'package:ssb_runner/training/difficulty/difficulty_codec.dart';
import 'package:ssb_runner/training/difficulty/difficulty_config.dart';
import 'package:ssb_runner/training/difficulty/difficulty_effect.dart';
import 'package:ssb_runner/training/difficulty/difficulty_environment.dart';
import 'package:ssb_runner/training/difficulty/difficulty_fingerprint.dart';
import 'package:ssb_runner/training/difficulty/difficulty_incoming.dart';
import 'package:ssb_runner/training/difficulty/difficulty_mapping.dart';
import 'package:ssb_runner/training/difficulty/difficulty_pileup.dart';
import 'package:ssb_runner/training/difficulty/difficulty_presets.dart';
import 'package:ssb_runner/training/difficulty/difficulty_resolver.dart';
import 'package:ssb_runner/training/difficulty/difficulty_selection.dart';
import 'package:ssb_runner/training/difficulty/difficulty_snapshot.dart';
import 'package:ssb_runner/training/difficulty/difficulty_validation.dart';

Map<String, Object?> _rawConfig([String source = 'standard']) => {
  'v': 1,
  'src': source,
  'speed': 108,
  'snr': 10,
  'hiss': true,
  'clip': true,
  'comp': 2,
  'qsb': {'on': true, 'lvl': 2},
  'off': {'on': true, 'lvl': 2},
  'var': {'on': true, 'lvl': 2},
  'hints': false,
  'qrn': {'on': true, 'lvl': 2},
  'beat': {'on': true, 'lvl': 2},
  'cw': {'on': true, 'lvl': 2},
  'rtty': {'on': false, 'lvl': 1},
  'speech': {'on': true, 'lvl': 2},
  'adj': {'on': true, 'lvl': 2},
  'leak': {'on': true, 'lvl': 2},
  'spl': {'on': true, 'lvl': 2},
  'stations': 3,
  'overlap': 2,
  'letters': 30,
  'floor': 10,
  'vol': {'on': true, 'lvl': 2},
  'spd': {'on': true, 'lvl': 2},
  'tone': {'on': true, 'lvl': 2},
  'freq': {'on': true, 'lvl': 2},
};

void main() {
  group('DifficultyEffect', () {
    test('tier codes decode and clamp', () {
      expect(DifficultyTier.tryFromCode(1), DifficultyTier.weak);
      expect(DifficultyTier.tryFromCode(2), DifficultyTier.medium);
      expect(DifficultyTier.tryFromCode(3), DifficultyTier.strong);
      expect(DifficultyTier.tryFromCode(4), isNull);
      expect(DifficultyTier.tryFromCode('2'), isNull);
      expect(DifficultyTier.weak.weaker, DifficultyTier.weak);
      expect(DifficultyTier.medium.weaker, DifficultyTier.weak);
      expect(DifficultyTier.strong.weaker, DifficultyTier.medium);
      expect(DifficultyTier.weak.stronger, DifficultyTier.medium);
      expect(DifficultyTier.strong.stronger, DifficultyTier.strong);
    });

    test('off/on keep the remembered tier and copy helpers work', () {
      const off = DifficultyEffect.off(DifficultyTier.strong);
      const on = DifficultyEffect.on();
      expect(off.enabled, isFalse);
      expect(off.tier, DifficultyTier.strong);
      expect(on.enabled, isTrue);
      expect(on.tier, DifficultyTier.weak);
      expect(
        off.withEnabled(value: true),
        const DifficultyEffect.on(DifficultyTier.strong),
      );
      expect(
        on.withTier(DifficultyTier.medium),
        const DifficultyEffect.on(DifficultyTier.medium),
      );
      expect(const DifficultyEffect.on(), const DifficultyEffect.on());
      expect(
        const DifficultyEffect.on().hashCode,
        const DifficultyEffect.on().hashCode,
      );
      expect(const DifficultyEffect.on(), isNot(off));
      expect(off, isNot(const DifficultyEffect.on(DifficultyTier.medium)));
    });
  });

  group('config parts copy and compare', () {
    const base = DifficultyPresetRegistry.standardConfig;
    test('voice/noise/signal/incoming', () {
      final voice = base.incoming.voice.copyWith(speedPercent: 99);
      expect(voice.speedPercent, 99);
      expect(voice.compression, base.incoming.voice.compression);
      expect(voice, isNot(base.incoming.voice));
      expect(voice.hashCode, isNot(base.incoming.voice.hashCode));
      expect(
        base.incoming.voice
            .copyWith(compression: DifficultyTier.strong)
            .compression,
        DifficultyTier.strong,
      );

      final noise = base.incoming.noise.copyWith(targetSnrDb: 5);
      expect(noise.targetSnrDb, 5);
      expect(noise, isNot(base.incoming.noise));
      expect(noise.hashCode, isNot(base.incoming.noise.hashCode));
      expect(
        base.incoming.noise.copyWith(receiverHiss: false).receiverHiss,
        isFalse,
      );
      expect(
        base.incoming.noise.copyWith(inSignalNoise: false).inSignalNoise,
        isFalse,
      );

      final signal = base.incoming.signal.copyWith(
        qsb: const DifficultyEffect.off(),
      );
      expect(signal, isNot(base.incoming.signal));
      expect(signal.hashCode, isNot(base.incoming.signal.hashCode));
      expect(
        base.incoming.signal
            .copyWith(carrierOffset: const DifficultyEffect.off())
            .carrierOffset
            .enabled,
        isFalse,
      );
      expect(
        base.incoming.signal
            .copyWith(signalVariation: const DifficultyEffect.off())
            .signalVariation
            .enabled,
        isFalse,
      );

      final incoming = base.incoming.copyWith(voice: voice);
      expect(incoming, isNot(base.incoming));
      expect(incoming.hashCode, isNot(base.incoming.hashCode));
      expect(base.incoming.copyWith(noise: noise).noise, noise);
      expect(base.incoming.copyWith(signal: signal).signal, signal);
      expect(base.incoming.copyWith(stageHints: true).stageHints, isTrue);
      expect(base.incoming.copyWith(), base.incoming);
    });

    test('qrm/adjacent/environment', () {
      final qrm = base.environment.qrm.copyWith(
        rtty: const DifficultyEffect.on(),
      );
      expect(qrm, isNot(base.environment.qrm));
      expect(qrm.hashCode, isNot(base.environment.qrm.hashCode));
      expect(
        base.environment.qrm
            .copyWith(beatWhistle: const DifficultyEffect.off())
            .beatWhistle
            .enabled,
        isFalse,
      );
      expect(
        base.environment.qrm
            .copyWith(cw: const DifficultyEffect.off())
            .cw
            .enabled,
        isFalse,
      );
      expect(
        base.environment.qrm
            .copyWith(offsetSpeech: const DifficultyEffect.off())
            .offsetSpeech
            .enabled,
        isFalse,
      );

      final adj = base.environment.adjacent.copyWith(
        leak: const DifficultyEffect.off(),
      );
      expect(adj, isNot(base.environment.adjacent));
      expect(adj.hashCode, isNot(base.environment.adjacent.hashCode));
      expect(
        base.environment.adjacent
            .copyWith(station: const DifficultyEffect.off())
            .station
            .enabled,
        isFalse,
      );
      expect(
        base.environment.adjacent
            .copyWith(splatter: const DifficultyEffect.off())
            .splatter
            .enabled,
        isFalse,
      );

      final env = base.environment.copyWith(qrm: qrm);
      expect(env, isNot(base.environment));
      expect(env.hashCode, isNot(base.environment.hashCode));
      expect(
        base.environment
            .copyWith(qrn: const DifficultyEffect.off())
            .qrn
            .enabled,
        isFalse,
      );
      expect(base.environment.copyWith(adjacent: adj).adjacent, adj);
      expect(base.environment.copyWith(), base.environment);
    });

    test('pileup layout and separation', () {
      final layout = base.pileup.layout.copyWith(stations: 4);
      expect(layout, isNot(base.pileup.layout));
      expect(layout.hashCode, isNot(base.pileup.layout.hashCode));
      expect(
        base.pileup.layout.copyWith(overlap: PileupOverlap.high).overlap,
        PileupOverlap.high,
      );
      expect(base.pileup.layout.copyWith(letterGapMs: 40).letterGapMs, 40);
      expect(base.pileup.layout.copyWith(weakestSnrDb: 20).weakestSnrDb, 20);

      final sep = base.pileup.separation.copyWith(
        volume: const DifficultyEffect.off(),
      );
      expect(sep, isNot(base.pileup.separation));
      expect(sep.hashCode, isNot(base.pileup.separation.hashCode));
      expect(
        base.pileup.separation
            .copyWith(speed: const DifficultyEffect.off())
            .speed
            .enabled,
        isFalse,
      );
      expect(
        base.pileup.separation
            .copyWith(timbre: const DifficultyEffect.off())
            .timbre
            .enabled,
        isFalse,
      );
      expect(
        base.pileup.separation
            .copyWith(frequency: const DifficultyEffect.off())
            .frequency
            .enabled,
        isFalse,
      );

      final pileup = base.pileup.copyWith(separation: sep);
      expect(pileup, isNot(base.pileup));
      expect(pileup.hashCode, isNot(base.pileup.hashCode));
      expect(base.pileup.copyWith(layout: layout).layout, layout);
      expect(base.pileup.copyWith(), base.pileup);

      final config = base.copyWith(pileup: pileup);
      expect(config, isNot(base));
      expect(config.hashCode, isNot(base.hashCode));
      expect(base.copyWith(incoming: base.incoming).incoming, base.incoming);
      expect(
        base.copyWith(environment: base.environment).environment,
        base.environment,
      );
      expect(
        base.copyWith(sourcePresetId: 'beginner').sourcePresetId,
        'beginner',
      );
      expect(base.copyWith(), base);

      expect(PileupOverlap.tryFromCode(1), PileupOverlap.low);
      expect(PileupOverlap.tryFromCode(9), isNull);
      expect(PileupOverlap.tryFromName('medium'), PileupOverlap.medium);
      expect(PileupOverlap.tryFromName('other'), isNull);
    });
  });

  group('preset registry and validation', () {
    test('registry exposes the three official presets', () {
      expect(DifficultyPresetRegistry.officialIds, [
        'beginner',
        'standard',
        'advanced',
      ]);
      expect(DifficultyPresetRegistry.all.map((p) => p.id), [
        'beginner',
        'standard',
        'advanced',
      ]);
      expect(DifficultyPresetRegistry.all.every((p) => p.version == 1), isTrue);
      expect(DifficultyPresetRegistry.isOfficialId('standard'), isTrue);
      expect(DifficultyPresetRegistry.isOfficialId('custom'), isFalse);
      expect(DifficultyPresetRegistry.isOfficialId(null), isFalse);
      expect(
        DifficultyPresetRegistry.presetForId('standard')!.config,
        DifficultyPresetRegistry.standardConfig,
      );
      expect(DifficultyPresetRegistry.presetForId('custom'), isNull);
      expect(DifficultyPresetRegistry.presetForId(null), isNull);
      expect(
        DifficultyPresetRegistry.configForId('beginner'),
        DifficultyPresetRegistry.beginnerConfig,
      );
      expect(DifficultyPresetRegistry.configForId('nope'), isNull);
      expect(
        DifficultyPresetRegistry.defaultConfig,
        DifficultyPresetRegistry.standardConfig,
      );
      expect(DifficultyPresetRegistry.versionForId('advanced'), 1);
      expect(DifficultyPresetRegistry.versionForId('unknown'), 1);
    });

    test('every preset validates', () {
      for (final preset in DifficultyPresetRegistry.all) {
        expect(
          validateDifficultyConfig(preset.config),
          isNull,
          reason: preset.id,
        );
        expect(isValidDifficultyConfig(preset.config), isTrue);
      }
    });

    test('validation reports the first invalid field', () {
      const base = DifficultyPresetRegistry.standardConfig;
      final badSource = DifficultyConfig(
        sourcePresetId: 'custom',
        incoming: base.incoming,
        environment: base.environment,
        pileup: base.pileup,
      );
      expect(
        validateDifficultyConfig(badSource),
        DifficultyConfigIssue.sourcePreset,
      );
      expect(
        validateDifficultyConfig(
          base.copyWith(
            incoming: base.incoming.copyWith(
              voice: base.incoming.voice.copyWith(speedPercent: 79),
            ),
          ),
        ),
        DifficultyConfigIssue.speed,
      );
      expect(
        validateDifficultyConfig(
          base.copyWith(
            incoming: base.incoming.copyWith(
              voice: base.incoming.voice.copyWith(speedPercent: 131),
            ),
          ),
        ),
        DifficultyConfigIssue.speed,
      );
      expect(
        validateDifficultyConfig(
          base.copyWith(
            incoming: base.incoming.copyWith(
              noise: base.incoming.noise.copyWith(targetSnrDb: -1),
            ),
          ),
        ),
        DifficultyConfigIssue.snr,
      );
      expect(
        validateDifficultyConfig(
          base.copyWith(
            incoming: base.incoming.copyWith(
              noise: base.incoming.noise.copyWith(targetSnrDb: 31),
            ),
          ),
        ),
        DifficultyConfigIssue.snr,
      );
      final layout = base.pileup.layout;
      expect(
        validateDifficultyConfig(
          base.copyWith(
            pileup: base.pileup.copyWith(layout: layout.copyWith(stations: 1)),
          ),
        ),
        DifficultyConfigIssue.stations,
      );
      expect(
        validateDifficultyConfig(
          base.copyWith(
            pileup: base.pileup.copyWith(layout: layout.copyWith(stations: 5)),
          ),
        ),
        DifficultyConfigIssue.stations,
      );
      expect(
        validateDifficultyConfig(
          base.copyWith(
            pileup: base.pileup.copyWith(
              layout: layout.copyWith(letterGapMs: 25),
            ),
          ),
        ),
        DifficultyConfigIssue.letterGap,
      );
      expect(
        validateDifficultyConfig(
          base.copyWith(
            pileup: base.pileup.copyWith(
              layout: layout.copyWith(weakestSnrDb: 5),
            ),
          ),
        ),
        DifficultyConfigIssue.weakestSnr,
      );
      expect(
        validateDifficultyConfig(
          base.copyWith(
            pileup: base.pileup.copyWith(
              layout: layout.copyWith(weakestSnrDb: 31),
            ),
          ),
        ),
        DifficultyConfigIssue.weakestSnr,
      );
    });
  });

  group('codec', () {
    test('config round-trips for every preset', () {
      for (final preset in DifficultyPresetRegistry.all) {
        final encoded = encodeDifficultyConfig(preset.config);
        expect(encoded['v'], 1);
        expect(decodeDifficultyConfig(encoded), preset.config);
        // JSON-decoded maps carry dynamic values, which decode just the same.
        final decoded = decodeDifficultyConfig(
          Map<String, Object?>.from(encoded),
        );
        expect(decoded, preset.config);
      }
    });

    test('config decode rejects malformed records', () {
      expect(decodeDifficultyConfig(null), isNull);
      expect(decodeDifficultyConfig('x'), isNull);
      expect(decodeDifficultyConfig({..._rawConfig(), 'v': 2}), isNull);
      expect(
        decodeDifficultyConfig({..._rawConfig(), 'src': 'custom'}),
        isNull,
      );
      expect(decodeDifficultyConfig({..._rawConfig(), 'src': 3}), isNull);
      for (final key in [
        'speed',
        'snr',
        'hiss',
        'clip',
        'hints',
        'comp',
        'qsb',
        'off',
        'var',
      ]) {
        expect(
          decodeDifficultyConfig({..._rawConfig(), key: null}),
          isNull,
          reason: key,
        );
      }
      for (final key in [
        'qrn',
        'beat',
        'cw',
        'rtty',
        'speech',
        'adj',
        'leak',
        'spl',
      ]) {
        expect(
          decodeDifficultyConfig({..._rawConfig(), key: null}),
          isNull,
          reason: key,
        );
      }
      for (final key in [
        'stations',
        'letters',
        'floor',
        'overlap',
        'vol',
        'spd',
        'tone',
        'freq',
      ]) {
        expect(
          decodeDifficultyConfig({..._rawConfig(), key: null}),
          isNull,
          reason: key,
        );
      }
      expect(
        decodeDifficultyConfig({
          ..._rawConfig(),
          'qsb': {'on': 'yes', 'lvl': 2},
        }),
        isNull,
      );
      expect(
        decodeDifficultyConfig({
          ..._rawConfig(),
          'qsb': {'on': true, 'lvl': 7},
        }),
        isNull,
      );
      expect(decodeDifficultyConfig({..._rawConfig(), 'qsb': 'on'}), isNull);
      expect(decodeDifficultyConfig({..._rawConfig(), 'stations': 9}), isNull);
      expect(decodeDifficultyConfig({..._rawConfig(), 'letters': 25}), isNull);
    });

    test('selection round-trips with and without a slot', () {
      const presetOnly = DifficultySelection.preset('beginner');
      expect(
        decodeDifficultySelection(encodeDifficultySelection(presetOnly)),
        presetOnly,
      );
      const withSlot = DifficultySelection.preset(
        'standard',
        DifficultyPresetRegistry.beginnerConfig,
      );
      final encodedPreset = encodeDifficultySelection(withSlot);
      expect(encodedPreset['slot'], isNotNull);
      expect(decodeDifficultySelection(encodedPreset), withSlot);
      const custom = DifficultySelection.custom(
        DifficultyPresetRegistry.advancedConfig,
      );
      final encoded = encodeDifficultySelection(custom);
      expect(encoded['selection'], 'custom');
      expect(encoded['basis'], 'advanced');
      expect(decodeDifficultySelection(encoded), custom);
      expect(
        decodeDifficultySelection(encoded)!.slot,
        DifficultyPresetRegistry.advancedConfig,
      );
      expect(decodeDifficultySelection(encoded)!.hashCode, custom.hashCode);
    });

    test('selection decode rejects malformed records', () {
      final valid = encodeDifficultySelection(
        const DifficultySelection.custom(
          DifficultyPresetRegistry.beginnerConfig,
        ),
      );
      expect(decodeDifficultySelection(null), isNull);
      expect(decodeDifficultySelection([1]), isNull);
      expect(decodeDifficultySelection({...valid, 'v': 9}), isNull);
      expect(decodeDifficultySelection({...valid, 'selection': 1}), isNull);
      expect(decodeDifficultySelection({...valid, 'basis': 'custom'}), isNull);
      expect(decodeDifficultySelection({...valid, 'basis': null}), isNull);
      expect(decodeDifficultySelection({...valid, 'basisVersion': 2}), isNull);
      expect(
        decodeDifficultySelection({...valid, 'basisVersion': '1'}),
        isNull,
      );
      expect(decodeDifficultySelection({...valid, 'slot': null}), isNull);
      expect(
        decodeDifficultySelection({
          ...valid,
          'slot': {'v': 2},
        }),
        isNull,
      );
      expect(
        decodeDifficultySelection({
          ...valid,
          'selection': 'nope',
          'slot': null,
        }),
        isNull,
      );
      expect(
        decodeDifficultySelection({
          ...valid,
          'selection': 'standard',
          'basis': 'standard',
          'slot': null,
        })?.presetId,
        'standard',
      );
      expect(
        decodeDifficultySelection({
          ...valid,
          'selection': 'standard',
          'basis': 'standard',
          'slot': encodeDifficultyConfig(
            DifficultyPresetRegistry.standardConfig,
          ),
        })?.slot,
        DifficultyPresetRegistry.standardConfig,
      );
      expect(
        decodeDifficultySelection({
          ...valid,
          'selection': 'standard',
          'basis': 'beginner',
        }),
        isNull,
      );
      expect(
        decodeDifficultySelection({
          ...valid,
          'selection': 'custom',
          'basis': 'standard',
          'slot': encodeDifficultyConfig(
            DifficultyPresetRegistry.beginnerConfig,
          ),
        }),
        isNull,
      );
    });
  });

  group('selection', () {
    test('official and custom selections resolve to the right config', () {
      const official = DifficultySelection.preset('beginner');
      expect(official.isCustom, isFalse);
      expect(official.basisId, 'beginner');
      expect(official.activeConfig, DifficultyPresetRegistry.beginnerConfig);
      expect(official.withSlot(null), official);
      expect(official.selectPreset('advanced').presetId, 'advanced');
      expect(
        official.selectCustom().slot,
        DifficultyPresetRegistry.defaultConfig,
      );
      expect(official.selectCustom().isCustom, isTrue);
      expect(official.selectPreset('advanced').slot, isNull);

      const custom = DifficultySelection.custom(
        DifficultyPresetRegistry.advancedConfig,
      );
      expect(custom.isCustom, isTrue);
      expect(custom.basisId, 'advanced');
      expect(custom.activeConfig, DifficultyPresetRegistry.advancedConfig);
      expect(
        custom.withSlot(null),
        const DifficultySelection.preset('standard'),
      );
      expect(
        custom.withSlot(DifficultyPresetRegistry.beginnerConfig).slot,
        DifficultyPresetRegistry.beginnerConfig,
      );
      expect(
        custom.withSlot(DifficultyPresetRegistry.beginnerConfig).isCustom,
        isTrue,
      );
      expect(custom.selectCustom(), custom);
      expect(
        custom.selectPreset('beginner').slot,
        DifficultyPresetRegistry.advancedConfig,
      );
      expect(
        custom.hashCode,
        const DifficultySelection.custom(
          DifficultyPresetRegistry.advancedConfig,
        ).hashCode,
      );
      expect(custom == official, isFalse);
      expect(
        custom ==
            const DifficultySelection.custom(
              DifficultyPresetRegistry.beginnerConfig,
            ),
        isFalse,
      );
    });
  });

  group('resolver presets', () {
    test('beginner run parameters match the design table', () {
      final resolved = resolveDifficulty(
        DifficultyPresetRegistry.beginnerConfig,
        modeId: 'run',
      );
      expect(resolved.identity.presetId, 'beginner');
      expect(resolved.identity.sourcePresetId, 'beginner');
      expect(resolved.identity.isCustom, isFalse);
      expect(resolved.presetVersion, 1);
      expect(resolved.isPileup, isFalse);
      expect(resolved.playbackRate, 1.0);
      expect(resolved.processorDrive, 1.15);
      expect(resolved.stageHints, isTrue);
      expect(resolved.station.carrierOffsetMaxHz, 0);
      expect(resolved.station.hasCarrierOffset, isFalse);
      expect(resolved.station.gainMinDb, 0);
      expect(resolved.station.gainMaxDb, 0);
      expect(resolved.station.hasGainVariation, isFalse);
      expect(resolved.noise.targetSnrDb, 20);
      expect(resolved.noise.hissEnabled, isTrue);
      expect(resolved.noise.clip.enabled, isTrue);
      expect(resolved.noise.clip.relativeDb, 30);
      expect(resolved.noise.environment.active, isTrue);
      expect(resolved.noise.environment.gain, closeTo(0.07905694, 1e-6));
      expect(resolved.environment.qsb, isNull);
      expect(resolved.environment.qrn!.db, -6);
      expect(resolved.environment.qrn!.rate, 1.5);
      final qrm = resolved.environment.qrm;
      expect(qrm.anyEnabled, isFalse);
      expect(qrm.beatWhistleDb, isNull);
      expect(qrm.cwDb, isNull);
      expect(qrm.rttyDb, isNull);
      expect(qrm.offsetSpeechDb, isNull);
      expect(resolved.environment.adjacent, isNull);
      expect(resolved.environment.anyEnabled, isTrue);
      expect(resolved.pileup, isNull);
    });

    test('standard run parameters match the design table', () {
      final resolved = resolveDifficulty(
        DifficultyPresetRegistry.standardConfig,
        modeId: 'search-and-pounce',
      );
      expect(resolved.playbackRate, 1.08);
      expect(resolved.processorDrive, 1.55);
      expect(resolved.stageHints, isFalse);
      expect(resolved.station.carrierOffsetMaxHz, 20);
      expect(resolved.station.hasCarrierOffset, isTrue);
      expect(resolved.station.gainMinDb, -1.5);
      expect(resolved.station.gainMaxDb, 2.0);
      expect(resolved.noise.targetSnrDb, 10);
      expect(resolved.noise.clip.relativeDb, 20);
      expect(resolved.noise.environment.gain, closeTo(0.25, 1e-9));
      expect(resolved.environment.qsb!.depth, 0.10);
      expect(resolved.environment.qsb!.rate, 0.5);
      expect(resolved.environment.qrn!.db, 0);
      expect(resolved.environment.qrn!.rate, 3.5);
      expect(resolved.environment.qrm.anyEnabled, isTrue);
      expect(resolved.environment.qrm.beatWhistleDb, -9);
      expect(resolved.environment.qrm.cwDb, -5);
      expect(resolved.environment.qrm.rttyDb, isNull);
      expect(resolved.environment.qrm.offsetSpeechDb, -5);
      expect(resolved.environment.adjacent!.stationDb, 28);
      expect(resolved.environment.adjacent!.leakDb, 33);
      expect(resolved.environment.adjacent!.splatterDb, -6);
      expect(resolved.pileup, isNull);
    });

    test('advanced pileup parameters match the design table', () {
      final resolved = resolveDifficulty(
        DifficultyPresetRegistry.advancedConfig,
        modeId: 'pileup',
      );
      expect(resolved.isPileup, isTrue);
      expect(resolved.playbackRate, 1.18);
      expect(resolved.processorDrive, 1.85);
      expect(resolved.station.carrierOffsetMaxHz, 35);
      expect(resolved.station.gainMinDb, -1.5);
      expect(resolved.station.gainMaxDb, 2.5);
      expect(resolved.noise.targetSnrDb, 3);
      expect(resolved.noise.clip.relativeDb, 16);
      expect(resolved.noise.environment.gain, closeTo(0.559684, 1e-5));
      expect(resolved.environment.qsb!.depth, 0.22);
      expect(resolved.environment.qsb!.rate, 1.0);
      expect(resolved.environment.qrn!.db, 2);
      expect(resolved.environment.qrn!.rate, 5.5);
      expect(resolved.environment.qrm.beatWhistleDb, -6);
      expect(resolved.environment.qrm.cwDb, -1.5);
      expect(resolved.environment.qrm.rttyDb, -5.5);
      expect(resolved.environment.qrm.offsetSpeechDb, -2);
      expect(resolved.environment.adjacent!.stationDb, 34);
      expect(resolved.environment.adjacent!.leakDb, 35);
      expect(resolved.environment.adjacent!.splatterDb, -3);
      final pileup = resolved.pileup!;
      expect(pileup.mix.stations, 4);
      expect(pileup.mix.interfererCount, 3);
      expect(pileup.mix.separation.gains, [0.841395, 0.749894, 0.707946]);
      expect(pileup.mix.separation.headroom, 0.80);
      expect(pileup.mix.spread.speedSpread, 0.07);
      expect(pileup.mix.spread.timbreDb, 4);
      expect(pileup.mix.spread.frequencyOffsetHz, 50);
      expect(pileup.mix.competitorSnrDb, 6);
      expect(pileup.timing.overlap, PileupOverlap.high);
      expect(pileup.timing.derivationId, 'advanced');
      expect(pileup.timing.minGapMs, 250);
      expect(pileup.timing.maxGapMs, 450);
      expect(pileup.timing.letterGapSamples, 960);
      expect(pileup.timing.algorithmVersion, 1);
      final expectedRms =
          referenceSpeechRms * 0.707946 * 0.80 * math.pow(10, -6 / 20);
      expect(
        pileup.mix.desiredBedRms(referenceSpeechRms),
        closeTo(expectedRms, 1e-9),
      );
    });

    test('standard and beginner pileup parameters', () {
      final standard = resolveDifficulty(
        DifficultyPresetRegistry.standardConfig,
        modeId: 'pileup',
      );
      expect(standard.pileup!.mix.stations, 3);
      expect(standard.pileup!.mix.separation.gains, [0.841395, 0.707946]);
      expect(standard.pileup!.mix.separation.headroom, 0.90);
      expect(standard.pileup!.mix.spread.speedSpread, 0.06);
      expect(standard.pileup!.mix.spread.timbreDb, 3);
      expect(standard.pileup!.mix.spread.frequencyOffsetHz, 50);
      expect(standard.pileup!.mix.competitorSnrDb, 10);
      expect(standard.pileup!.timing.derivationId, 'standard');
      expect(standard.pileup!.timing.minGapMs, 350);
      expect(standard.pileup!.timing.maxGapMs, 600);
      expect(standard.pileup!.timing.letterGapSamples, 720);

      final beginner = resolveDifficulty(
        DifficultyPresetRegistry.beginnerConfig,
        modeId: 'pileup',
      );
      expect(beginner.pileup!.mix.stations, 2);
      expect(beginner.pileup!.mix.separation.gains, [0.794328]);
      expect(beginner.pileup!.mix.separation.headroom, 1.0);
      expect(beginner.pileup!.mix.spread.speedSpread, 0.04);
      expect(beginner.pileup!.mix.spread.timbreDb, 2);
      expect(beginner.pileup!.mix.spread.frequencyOffsetHz, 0);
      expect(beginner.pileup!.mix.competitorSnrDb, 26);
      expect(beginner.pileup!.timing.derivationId, 'beginner');
      expect(beginner.pileup!.timing.minGapMs, 500);
      expect(beginner.pileup!.timing.maxGapMs, 800);
      expect(beginner.pileup!.timing.letterGapSamples, 480);
    });
  });

  group('resolver independent controls', () {
    const base = DifficultyPresetRegistry.standardConfig;

    test('hiss and clip noise budgets are independent', () {
      final hissOnly = resolveDifficulty(
        base.copyWith(
          incoming: base.incoming.copyWith(
            noise: base.incoming.noise.copyWith(inSignalNoise: false),
          ),
        ),
        modeId: 'run',
      );
      expect(hissOnly.noise.clip.enabled, isFalse);
      expect(hissOnly.noise.clip.relativeDb, 20);
      expect(hissOnly.noise.environment.gain, closeTo(0.25, 1e-9));
      expect(hissOnly.noise.environment.active, isTrue);

      final clipOnly = resolveDifficulty(
        base.copyWith(
          incoming: base.incoming.copyWith(
            noise: base.incoming.noise.copyWith(receiverHiss: false),
          ),
        ),
        modeId: 'run',
      );
      expect(clipOnly.noise.hissEnabled, isFalse);
      expect(clipOnly.noise.clip.enabled, isTrue);
      expect(clipOnly.noise.clip.relativeDb, 10);
      expect(clipOnly.noise.environment.gain, closeTo(0.25, 1e-9));
      expect(clipOnly.noise.environment.active, isTrue);

      final clipOnlyPileup = resolveDifficulty(
        base.copyWith(
          incoming: base.incoming.copyWith(
            noise: base.incoming.noise.copyWith(receiverHiss: false),
          ),
        ),
        modeId: 'pileup',
      );
      expect(clipOnlyPileup.noise.clip.relativeDb, 13);

      final snrZero = resolveDifficulty(
        base.copyWith(
          incoming: base.incoming.copyWith(
            noise: base.incoming.noise.copyWith(
              targetSnrDb: 0,
              receiverHiss: false,
            ),
          ),
        ),
        modeId: 'run',
      );
      expect(snrZero.noise.clip.relativeDb, 0);
      expect(snrZero.noise.clip.enabled, isTrue);

      // Clip only at 0 dB: total noise equals speech, clip keeps full RMS.
      final silentBudget = resolveDifficulty(
        base.copyWith(
          incoming: base.incoming.copyWith(
            noise: base.incoming.noise.copyWith(
              receiverHiss: false,
              inSignalNoise: false,
            ),
          ),
          environment: base.environment.copyWith(
            qrn: const DifficultyEffect.off(),
            qrm: base.environment.qrm.copyWith(
              beatWhistle: const DifficultyEffect.off(),
              cw: const DifficultyEffect.off(),
              offsetSpeech: const DifficultyEffect.off(),
            ),
            adjacent: base.environment.adjacent.copyWith(
              station: const DifficultyEffect.off(),
            ),
          ),
        ),
        modeId: 'run',
      );
      expect(silentBudget.noise.hissEnabled, isFalse);
      expect(silentBudget.noise.clip.enabled, isFalse);
      expect(silentBudget.noise.environment.active, isFalse);
    });

    test('weak and strong tiers map through every table', () {
      final weak = resolveDifficulty(
        DifficultyPresetRegistry.beginnerConfig.copyWith(
          incoming: DifficultyPresetRegistry.beginnerConfig.incoming.copyWith(
            voice: const DifficultyVoice(
              speedPercent: 80,
              compression: DifficultyTier.weak,
            ),
            noise: const DifficultyNoise(
              targetSnrDb: 30,
              receiverHiss: true,
              inSignalNoise: false,
            ),
            signal: const DifficultySignal(
              qsb: DifficultyEffect.on(),
              carrierOffset: DifficultyEffect.on(),
              signalVariation: DifficultyEffect.on(),
            ),
          ),
          environment: const DifficultyEnvironment(
            qrn: DifficultyEffect.on(),
            qrm: DifficultyQrm(
              beatWhistle: DifficultyEffect.on(),
              cw: DifficultyEffect.on(),
              rtty: DifficultyEffect.on(),
              offsetSpeech: DifficultyEffect.on(),
            ),
            adjacent: DifficultyAdjacent(
              station: DifficultyEffect.on(),
              leak: DifficultyEffect.on(),
              splatter: DifficultyEffect.on(),
            ),
          ),
          pileup: DifficultyPileup(
            layout: DifficultyPresetRegistry.beginnerConfig.pileup.layout
                .copyWith(stations: 4),
            separation: const DifficultySeparation(
              volume: DifficultyEffect.on(DifficultyTier.strong),
              speed: DifficultyEffect.off(),
              timbre: DifficultyEffect.off(),
              frequency: DifficultyEffect.on(DifficultyTier.strong),
            ),
          ),
        ),
        modeId: 'pileup',
      );
      expect(weak.playbackRate, 0.8);
      expect(weak.station.carrierOffsetMaxHz, 10);
      expect(weak.station.gainMinDb, -1.0);
      expect(weak.station.gainMaxDb, 1.5);
      expect(weak.noise.clip.relativeDb, 43);
      expect(weak.environment.qsb!.depth, 0.06);
      expect(weak.environment.qsb!.rate, 0.35);
      expect(weak.environment.qrn!.db, -6);
      expect(weak.environment.qrm.beatWhistleDb, -12);
      expect(weak.environment.qrm.cwDb, -8);
      expect(weak.environment.qrm.rttyDb, -8);
      expect(weak.environment.qrm.offsetSpeechDb, -8);
      expect(weak.environment.adjacent!.stationDb, 22);
      expect(weak.environment.adjacent!.leakDb, 30);
      expect(weak.environment.adjacent!.splatterDb, -9);
      expect(weak.pileup!.mix.separation.gains, [0.841395, 0.749894, 0.707946]);
      expect(weak.pileup!.mix.separation.headroom, 0.80);
      expect(weak.pileup!.mix.spread.speedSpread, 0);
      expect(weak.pileup!.mix.spread.timbreDb, 0);
      expect(weak.pileup!.mix.spread.frequencyOffsetHz, 75);

      final disabledChildren = resolveDifficulty(
        base.copyWith(
          environment: base.environment.copyWith(
            qrn: const DifficultyEffect.on(DifficultyTier.strong),
            qrm: base.environment.qrm.copyWith(
              rtty: const DifficultyEffect.on(DifficultyTier.strong),
            ),
            adjacent: const DifficultyAdjacent(
              station: DifficultyEffect.on(DifficultyTier.strong),
              leak: DifficultyEffect.off(DifficultyTier.strong),
              splatter: DifficultyEffect.off(DifficultyTier.strong),
            ),
          ),
          pileup: base.pileup.copyWith(
            separation: base.pileup.separation.copyWith(
              volume: const DifficultyEffect.off(DifficultyTier.strong),
              frequency: const DifficultyEffect.on(),
            ),
          ),
        ),
        modeId: 'pileup',
      );
      expect(disabledChildren.environment.qrn!.db, 2);
      expect(disabledChildren.environment.qrm.rttyDb, -5.5);
      expect(disabledChildren.environment.adjacent!.stationDb, 34);
      expect(disabledChildren.environment.adjacent!.leakDb, isNull);
      expect(disabledChildren.environment.adjacent!.splatterDb, isNull);
      expect(disabledChildren.pileup!.mix.separation.gains, [1, 1]);
      expect(disabledChildren.pileup!.mix.separation.headroom, 1);
      expect(disabledChildren.pileup!.mix.spread.frequencyOffsetHz, 25);
    });

    test('invalid config throws and selection falls back safely', () {
      final bad = base.copyWith(
        incoming: base.incoming.copyWith(
          voice: base.incoming.voice.copyWith(speedPercent: 200),
        ),
      );
      expect(
        () => resolveDifficulty(bad, modeId: 'run'),
        throwsA(isA<ArgumentError>()),
      );

      final invalidSelection = DifficultySelection.preset('standard', bad);
      final fallback = resolveSelectionDifficulty(invalidSelection, 'run');
      expect(fallback.identity.presetId, 'standard');
      expect(fallback.config, DifficultyPresetRegistry.standardConfig);

      final custom = resolveSelectionDifficulty(
        const DifficultySelection.custom(
          DifficultyPresetRegistry.beginnerConfig,
        ),
        'run',
      );
      expect(custom.identity.isCustom, isTrue);
      expect(custom.identity.presetId, 'custom');
      expect(custom.identity.sourcePresetId, 'beginner');
      expect(custom.config, DifficultyPresetRegistry.beginnerConfig);

      final officialWithSlot = resolveSelectionDifficulty(
        const DifficultySelection.preset(
          'advanced',
          DifficultyPresetRegistry.beginnerConfig,
        ),
        'run',
      );
      expect(officialWithSlot.config, DifficultyPresetRegistry.advancedConfig);
      expect(officialWithSlot.identity.isCustom, isFalse);
    });
  });

  group('fingerprints and snapshots', () {
    const base = DifficultyPresetRegistry.standardConfig;

    test('fingerprints ignore source, disabled memory and inactive modes', () {
      final resolved = resolveDifficulty(base, modeId: 'run');
      final sameValues = base.copyWith(
        sourcePresetId: 'beginner',
        incoming: base.incoming.copyWith(
          signal: base.incoming.signal.copyWith(
            qsb: const DifficultyEffect.on(DifficultyTier.strong),
          ),
        ),
        pileup: base.pileup.copyWith(
          layout: base.pileup.layout.copyWith(stations: 4),
        ),
      );
      // qsb is on in the base too, only its tier changed -> different.
      expect(
        trainingFingerprintFor(sameValues, 'run', randomStreams: 1),
        isNot(resolved.trainingFingerprint),
      );
      expect(
        bedFingerprintFor(sameValues, randomStreams: 1),
        resolved.bedFingerprint,
      );

      final sourceOnly = base.copyWith(sourcePresetId: 'beginner');
      expect(
        trainingFingerprintFor(sourceOnly, 'run', randomStreams: 1),
        resolved.trainingFingerprint,
      );
      expect(
        trainingFingerprintFor(base, 'run', randomStreams: 1),
        resolved.trainingFingerprint,
      );
      expect(
        trainingFingerprintFor(base, 'pileup', randomStreams: 1),
        isNot(resolved.trainingFingerprint),
      );

      final remembered = base.copyWith(
        incoming: base.incoming.copyWith(
          signal: base.incoming.signal.copyWith(
            carrierOffset: const DifficultyEffect.off(DifficultyTier.strong),
          ),
        ),
      );
      final remembered2 = base.copyWith(
        incoming: base.incoming.copyWith(
          signal: base.incoming.signal.copyWith(
            carrierOffset: const DifficultyEffect.off(),
          ),
        ),
      );
      expect(
        trainingFingerprintFor(remembered, 'run', randomStreams: 1),
        trainingFingerprintFor(remembered2, 'run', randomStreams: 1),
      );

      final adjacentOff = base.copyWith(
        environment: base.environment.copyWith(
          adjacent: base.environment.adjacent.copyWith(
            station: const DifficultyEffect.off(),
            leak: const DifficultyEffect.on(DifficultyTier.strong),
          ),
        ),
      );
      final adjacentOff2 = base.copyWith(
        environment: base.environment.copyWith(
          adjacent: base.environment.adjacent.copyWith(
            station: const DifficultyEffect.off(),
            leak: const DifficultyEffect.off(),
          ),
        ),
      );
      expect(
        trainingFingerprintFor(adjacentOff, 'run', randomStreams: 1),
        trainingFingerprintFor(adjacentOff2, 'run', randomStreams: 1),
      );
      expect(
        bedFingerprintFor(adjacentOff, randomStreams: 1),
        bedFingerprintFor(adjacentOff2, randomStreams: 1),
      );
      expect(
        bedFingerprintFor(adjacentOff, randomStreams: 1),
        isNot(resolved.bedFingerprint),
      );

      final snrOnly = base.copyWith(
        incoming: base.incoming.copyWith(
          noise: base.incoming.noise.copyWith(targetSnrDb: 20),
        ),
      );
      expect(
        trainingFingerprintFor(snrOnly, 'run', randomStreams: 1),
        isNot(resolved.trainingFingerprint),
      );
      expect(
        bedFingerprintFor(snrOnly, randomStreams: 1),
        resolved.bedFingerprint,
      );

      final hissOff = base.copyWith(
        incoming: base.incoming.copyWith(
          noise: base.incoming.noise.copyWith(receiverHiss: false),
        ),
      );
      expect(
        bedFingerprintFor(hissOff, randomStreams: 1),
        isNot(resolved.bedFingerprint),
      );

      final inactivePileup = base.copyWith(
        pileup: base.pileup.copyWith(
          separation: base.pileup.separation.copyWith(
            volume: const DifficultyEffect.off(),
          ),
        ),
      );
      expect(
        trainingFingerprintFor(inactivePileup, 'run', randomStreams: 1),
        resolved.trainingFingerprint,
      );
      expect(
        trainingFingerprintFor(inactivePileup, 'pileup', randomStreams: 1),
        isNot(trainingFingerprintFor(base, 'pileup', randomStreams: 1)),
      );

      final disabledChildren = base.copyWith(
        environment: base.environment.copyWith(
          adjacent: base.environment.adjacent.copyWith(
            leak: const DifficultyEffect.off(DifficultyTier.strong),
            splatter: const DifficultyEffect.off(),
          ),
        ),
      );
      final disabledChildren2 = base.copyWith(
        environment: base.environment.copyWith(
          adjacent: base.environment.adjacent.copyWith(
            leak: const DifficultyEffect.off(),
            splatter: const DifficultyEffect.off(DifficultyTier.strong),
          ),
        ),
      );
      expect(
        trainingFingerprintFor(disabledChildren, 'run', randomStreams: 1),
        trainingFingerprintFor(disabledChildren2, 'run', randomStreams: 1),
      );
      expect(
        bedFingerprintFor(disabledChildren, randomStreams: 1),
        bedFingerprintFor(disabledChildren2, randomStreams: 1),
      );
    });

    test('snapshot captures, encodes and restores valid configs', () {
      final resolved = resolveDifficulty(base, modeId: 'pileup', custom: true);
      final snapshot = DifficultySnapshot.capture(resolved);
      expect(snapshot.fingerprint, resolved.trainingFingerprint);
      expect(snapshot.config, base);
      final json = snapshot.toJson();
      final decoded = DifficultySnapshot.fromJson(json);
      expect(decoded, isNotNull);
      expect(decoded!.fingerprint, snapshot.fingerprint);
      expect(decoded.config, base);

      final restored = restoreSnapshotDifficulty(
        decoded,
        modeId: 'pileup',
        custom: true,
      );
      expect(restored, isNotNull);
      expect(restored!.identity.isCustom, isTrue);
      expect(restored.trainingFingerprint, resolved.trainingFingerprint);
      expect(
        restoreSnapshotDifficulty(decoded, modeId: 'run', custom: true),
        isNull,
      );

      const tampered = DifficultySnapshot(
        fingerprint: 'deadbeef',
        config: base,
      );
      expect(
        restoreSnapshotDifficulty(tampered, modeId: 'pileup', custom: true),
        isNull,
      );

      final invalidConfig = base.copyWith(
        incoming: base.incoming.copyWith(
          voice: base.incoming.voice.copyWith(speedPercent: 999),
        ),
      );
      expect(
        restoreSnapshotDifficulty(
          DifficultySnapshot(
            fingerprint: resolved.trainingFingerprint,
            config: invalidConfig,
          ),
          modeId: 'pileup',
          custom: true,
        ),
        isNull,
      );
    });

    test('snapshot decode rejects malformed input', () {
      expect(DifficultySnapshot.fromJson(null), isNull);
      expect(DifficultySnapshot.fromJson('x'), isNull);
      expect(
        DifficultySnapshot.fromJson({
          'fp': '',
          'c': encodeDifficultyConfig(base),
        }),
        isNull,
      );
      expect(
        DifficultySnapshot.fromJson({
          'fp': 3,
          'c': encodeDifficultyConfig(base),
        }),
        isNull,
      );
      expect(DifficultySnapshot.fromJson({'fp': 'abc'}), isNull);
      expect(
        DifficultySnapshot.fromJson({
          'fp': 'abc',
          'c': {'v': 2},
        }),
        isNull,
      );
    });

    test(
      'session restore handles official, custom and mismatched snapshots',
      () {
        final official = resolveDifficulty(
          DifficultyPresetRegistry.beginnerConfig,
          modeId: 'run',
        );
        final officialSnapshot = DifficultySnapshot.capture(official);
        final restoredOfficial = restoreSessionDifficulty(
          difficultyId: 'beginner',
          modeId: 'run',
          snapshot: officialSnapshot,
        );
        expect(restoredOfficial!.identity.presetId, 'beginner');

        final noSnapshot = restoreSessionDifficulty(
          difficultyId: 'beginner',
          modeId: 'run',
        );
        expect(noSnapshot!.trainingFingerprint, official.trainingFingerprint);
        expect(
          restoreSessionDifficulty(difficultyId: 'unknown', modeId: 'run'),
          isNull,
        );
        expect(
          restoreSessionDifficulty(
            difficultyId: 'beginner',
            modeId: 'run',
            snapshot: const DifficultySnapshot(
              fingerprint: 'bad',
              config: DifficultyPresetRegistry.beginnerConfig,
            ),
          ),
          isNull,
        );
        expect(
          restoreSessionDifficulty(
            difficultyId: 'standard',
            modeId: 'run',
            snapshot: officialSnapshot,
          ),
          isNull,
        );

        final customConfig = DifficultyPresetRegistry.standardConfig.copyWith(
          incoming: DifficultyPresetRegistry.standardConfig.incoming.copyWith(
            noise: DifficultyPresetRegistry.standardConfig.incoming.noise
                .copyWith(targetSnrDb: 15),
          ),
        );
        final custom = resolveDifficulty(
          customConfig,
          modeId: 'run',
          custom: true,
        );
        final customSnapshot = DifficultySnapshot.capture(custom);
        final restoredCustom = restoreSessionDifficulty(
          difficultyId: 'custom',
          modeId: 'run',
          snapshot: customSnapshot,
        );
        expect(restoredCustom!.identity.isCustom, isTrue);
        expect(restoredCustom.config, customConfig);
        expect(
          restoreSessionDifficulty(difficultyId: 'custom', modeId: 'run'),
          isNull,
        );

        // A snapshot whose config differs from the official preset fails.
        expect(
          restoreSessionDifficulty(
            difficultyId: 'standard',
            modeId: 'run',
            snapshot: customSnapshot,
          ),
          isNull,
        );
        // Custom restore requires a snapshot captured for the same mode.
        expect(
          restoreSessionDifficulty(
            difficultyId: 'custom',
            modeId: 'pileup',
            snapshot: customSnapshot,
          ),
          isNull,
        );
      },
    );
  });

  test('mapping constants shared with the audio layer stay in sync', () {
    expect(referenceSpeechRms, 0.1);
    expect(noiseBedReferenceRms, 0.12);
    expect(DifficultyMapping.minSpeedPercent, 80);
    expect(DifficultyMapping.maxSpeedPercent, 130);
    expect(DifficultyMapping.letterGapChoicesMs, [20, 30, 40]);
    expect(DifficultyMapping.samplesPerMs, 24);
    expect(DifficultyMapping.intermittentGainCeiling, 4);
  });
}
