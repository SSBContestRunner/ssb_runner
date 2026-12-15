import 'dart:math';
import 'dart:typed_data';

import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/audio/mix_pileup.dart';
import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/audio/pileup_timing.dart';
import 'package:ssb_runner/audio/ssb_frequency_shift.dart';
import 'package:ssb_runner/audio/ssb_passband.dart';
import 'package:ssb_runner/logging/app_logger.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/training/session_random.dart';
import 'package:ssb_runner/training/training_profile.dart';

/// Mixes the callers of one pile-up round into the PCM both live playback and
/// the next-question pre-synthesis play.
///
/// Both paths go through this class, so they always produce identical bytes.
class ContestPileupComposer {
  const new({
    required this.loader,
    required this.settings,
    this.audioSeed = 0,
    this.difficulty,
  });

  final AudioLoader loader;
  final AppSettings settings;
  final int audioSeed;
  final TrainingDifficulty? difficulty;

  PhonicType get phonicType => settings.phonicType;

  /// Builds the mix for [calls] in [accentDirs], or null when every clip is
  /// missing.
  Future<Uint8List?> compose(
    List<String> calls,
    List<String> accentDirs, {
    int roundGeneration = 0,
  }) async {
    final pieces = await _loadPieces(calls, accentDirs);
    if (_allMissing(pieces)) {
      return null;
    }
    final activeDifficulty = difficulty ?? settings.difficulty;
    final stationPcms = _renderStations(pieces, calls, activeDifficulty);
    final drawnGapsMs = SessionRandom.pileupGapsMs(
      PileupGapRequest(
        audioSeed: audioSeed,
        difficultyId: activeDifficulty.id,
        roundGeneration: roundGeneration,
        callsigns: calls,
      ),
      gapRangeMs: (
        min: activeDifficulty.pileupMinGapMs,
        max: activeDifficulty.pileupMaxGapMs,
      ),
    );
    final timing = planPileupTiming(
      stationSamples: <int>[for (final pcm in stationPcms) pcm.length ~/ 2],
      drawnGapsMs: drawnGapsMs,
      minGapMs: activeDifficulty.pileupMinGapMs,
      playbackRate: activeDifficulty.playbackRate,
    );
    _logMix(
      (stations: stationPcms.length, roundGeneration: roundGeneration),
      accentDirs,
      activeDifficulty,
      (drawnGapsMs: drawnGapsMs, timing: timing),
    );

    if (stationPcms.length <= 1) {
      return stationPcms.first;
    }
    return mixPileup(
      stationPcms.first,
      _interferers(stationPcms, timing.offsetSamples),
    );
  }

  Future<List<List<Uint8List>>> _loadPieces(
    List<String> calls,
    List<String> accentDirs,
  ) => Future.wait(<Future<List<Uint8List>>>[
    for (var index = 0; index < calls.length; index++)
      loader.loadCallsignPieces(
        accentDirs[index],
        CallsignPayload(
          callsign: calls[index],
          phonicType: settings.phonicType,
        ),
      ),
  ]);

  bool _allMissing(List<List<Uint8List>> pieces) =>
      pieces.every((parts) => parts.every((part) => part.isEmpty));

  void _logMix(
    ({int stations, int roundGeneration}) meta,
    List<String> accentDirs,
    TrainingDifficulty activeDifficulty,
    ({List<int> drawnGapsMs, PileupTimingPlan timing}) schedule,
  ) {
    log.debug(
      'pile-up mix',
      tag: 'audio.pileup',
      fields: {
        'stations': meta.stations,
        'accents': accentDirs.join(','),
        'gains': activeDifficulty.pileupInterfererGains.join(','),
        'headroom': activeDifficulty.pileupHeadroom,
        'frequencyOffsetHz': activeDifficulty.pileupFrequencyOffsetHz,
        'roundGeneration': meta.roundGeneration,
        'difficulty': activeDifficulty.id,
        'playbackRate': activeDifficulty.playbackRate,
        'drawnGapsMs': schedule.drawnGapsMs,
        'startMs': schedule.timing.startMs,
        'offsetSamples': schedule.timing.offsetSamples,
        'compressed': schedule.timing.compressed,
        'estimatedDurationMs': schedule.timing.estimatedDurationMs,
      },
    );
  }

  List<Uint8List> _renderStations(
    List<List<Uint8List>> pieces,
    List<String> calls,
    TrainingDifficulty activeDifficulty,
  ) {
    final stations = <Uint8List>[
      _render(
        pieces.first,
        calls.first,
        _targetTone(activeDifficulty),
        activeDifficulty,
      ),
    ];
    for (var index = 1; index < pieces.length; index++) {
      final callsign = calls[index];
      final hash = _pileupHash(callsign);
      final gains = activeDifficulty.pileupInterfererGains;
      final gain = gains[(index - 1).clamp(0, gains.length - 1)];
      stations.add(
        _render(
          pieces[index],
          callsign,
          _interfererTone(hash, index, activeDifficulty, gain),
          activeDifficulty,
        ),
      );
    }
    return stations;
  }

  List<PileupInterferer> _interferers(
    List<Uint8List> stationPcms,
    List<int> offsetSamples,
  ) => <PileupInterferer>[
    for (var index = 1; index < stationPcms.length; index++)
      PileupInterferer(
        pcm: stationPcms[index],
        gain: 1,
        slot: PileupSlot(offsetSamples: offsetSamples[index]),
      ),
  ];

  /// The station being worked: no offset, no tilt, half the fading.
  _VoiceTone _targetTone(TrainingDifficulty difficulty) => _VoiceTone(
    color: const _VoiceColor(rate: 1, shiftHz: 0, timbreDb: 0),
    fading: _VoiceFading(depth: difficulty.qsbDepth * 0.5, phase: 0),
    targetRms: referenceSpeechRms * difficulty.pileupHeadroom,
  );

  /// One interferer: its own speed, tilt, offset and fading, all derived from
  /// the stable hash of its callsign.
  _VoiceTone _interfererTone(
    int hash,
    int index,
    TrainingDifficulty difficulty,
    double gain,
  ) => _VoiceTone(
    color: _VoiceColor(
      rate: 1 + _pileupRateJitter(hash, difficulty.pileupSpeedSpread),
      shiftHz: index == 1 ? difficulty.pileupFrequencyOffsetHz : 0,
      timbreDb: difficulty.pileupTimbreDb * (hash.isEven ? 1 : -1),
    ),
    fading: _VoiceFading(
      depth: difficulty.qsbDepth,
      phase: (hash % 360) * pi / 180,
    ),
    targetRms: referenceSpeechRms * gain * difficulty.pileupHeadroom,
  );

  /// Applies every per-station effect to one station's clips.
  Uint8List _render(
    List<Uint8List> parts,
    String callsign,
    _VoiceTone tone,
    TrainingDifficulty activeDifficulty,
  ) {
    final color = tone.color;
    var pcm = _joinPiecesWithGaps(
      parts,
      _letterGapFor(
        _pileupHash(callsign),
        activeDifficulty.pileupLetterGapSamples,
      ),
    );
    if (color.rate != 1.0) {
      pcm = resamplePcmLinear(pcm, color.rate);
    }
    if (color.shiftHz != 0) {
      // Small offsets only: shifting an SSB voice by hundreds of hertz destroys
      // intelligibility, and the passband filter then makes the down-shifted
      // station several dB quieter.
      pcm = frequencyShiftPcm(
        pcm,
        shiftHz: color.shiftHz.toDouble(),
        bandLimit: false,
      );
    }
    if (color.timbreDb != 0) {
      pcm = applyTimbreTilt(pcm, gainDb: color.timbreDb);
    }
    if (tone.fading.depth > 0 && activeDifficulty.qsbRate > 0) {
      pcm = applyQsbEnvelope(
        pcm,
        QsbEnvelope(
          depth: tone.fading.depth,
          rate: activeDifficulty.qsbRate,
          phase: tone.fading.phase,
        ),
      );
    }
    // Closed-loop level: normalise *after* every per-station effect, so a
    // resample, shift or EQ can never turn the intended -2 dB into -8 dB.
    return normalizeSpeechPcm(
      pcm,
      targetRms: tone.targetRms,
      peakCeiling: 0.95,
    );
  }
}

/// Everything that makes one station inside the mix distinct.
class _VoiceTone {
  const new({
    required this.color,
    required this.fading,
    required this.targetRms,
  });

  /// Speed, offset and tilt applied to the station's clips.
  final _VoiceColor color;
  final _VoiceFading fading;

  /// Level the station is normalised to.
  final double targetRms;
}

/// The pitch-domain coloration of one station.
class _VoiceColor {
  const new({
    required this.rate,
    required this.shiftHz,
    required this.timbreDb,
  });

  /// Speech-rate multiplier.
  final double rate;

  /// Frequency offset in hertz; only the first interferer is shifted.
  final int shiftHz;

  /// Tilt of the station's timbre, in dB.
  final double timbreDb;
}

/// Fading envelope of one station.
class _VoiceFading {
  const new({required this.depth, required this.phase});

  final double depth;
  final double phase;
}

/// Joins per-character PCM clips with a deterministic silence gap.
Uint8List _joinPiecesWithGaps(List<Uint8List> pieces, int gapSamples) {
  final builder = BytesBuilder();
  final silence = gapSamples > 0 ? Uint8List(gapSamples * 2) : null;
  for (var index = 0; index < pieces.length; index++) {
    builder.add(pieces[index]);
    if (silence != null && index + 1 < pieces.length) {
      builder.add(silence);
    }
  }
  return builder.toBytes();
}

/// Adds a small per-station variation to the base letter gap.
int _letterGapFor(int hash, int base) =>
    base <= 0 ? 0 : base + (hash >> 9) % (base ~/ 2 + 1);

/// Stable per-callsign hash used to derive pile-up parameters.
///
/// A small multiplier keeps the arithmetic inside 2^53, so the result is
/// bit-identical on native and on the web (where `int` is a JS number).
int _pileupHash(String value) {
  var hash = 0;
  for (final code in value.codeUnits) {
    hash = (hash * 31 + code) & 0x7FFFFFFF;
  }
  return hash;
}

/// Deterministic relative speech-rate jitter in +/-[spread].
double _pileupRateJitter(int hash, double spread) {
  final unit = (((hash >> 7) % 1001) / 1000) * 2 - 1;
  return unit * spread;
}
