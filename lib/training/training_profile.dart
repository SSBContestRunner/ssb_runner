import 'dart:math';
import 'dart:typed_data';

import 'package:ssb_runner/audio/noise_bed.dart';
import 'package:ssb_runner/audio/pcm_level.dart';
import 'package:ssb_runner/audio/ssb_passband.dart';
import 'package:ssb_runner/training/session_random.dart';
import 'package:ssb_runner/training/training_session.dart';

part 'training_profile_audio.dart';
part 'training_profile_difficulty.dart';
part 'training_profile_effects.dart';

/// A practice profile is intentionally independent from a contest definition.
/// This keeps one ruleset usable in a clean beginner exercise and in a noisy
/// pile-up without duplicating the scoring implementation.
enum TrainingMode {
  run('run', 'Run', 'Callers answer your CQ in sequence'),
  searchAndPounce(
    'search-and-pounce',
    'S&P',
    'Find and work one station at a time',
  ),
  pileup('pileup', 'Pile-up', 'Pull and work any caller from the pile-up');

  new(this.id, this.label, this.description);
  final String id;
  final String label;
  final String description;

  static TrainingMode fromId(String? id) => TrainingMode.values.firstWhere(
    (mode) => mode.id == id,
    orElse: () => TrainingMode.run,
  );
}

/// Difficulty separates the receiver noise bed (constant hiss between signals)
/// from the in-signal SNR noise and the QSB envelope (see design §5.2).
///
/// The bed level is no longer a hand-tuned gain. [targetSnrDb] is the design
/// intent, and [noiseBedGain] is derived from it so that the bed, the in-signal
/// noise, the user volume and the speech reference level all share one budget.
///
/// The values are grouped per audio layer because the strict gates cap every
/// constructor at four parameters (docs/design/quality_gates_strict.md §3); the
/// getters below are the read API.
enum TrainingDifficulty {
  beginner(
    'beginner',
    'Beginner',
    _DifficultyAudio(
      playbackRate: 1,
      noise: _DifficultyNoise(
        target: _SnrTargets(targetSnrDb: 20, snrNoiseDb: 30),
        qrn: _QrnLevel(rate: 0.2, peakDb: 12),
        interference: <NoiseInterference>{},
      ),
      qsb: _DifficultyQsb(depth: 0, rate: 0),
      pileup: _DifficultyPileup(
        layout: _PileupLayout(
          callers: 0,
          gapRangeMs: (min: 500, max: 800),
          letterGapSamples: 480,
          frequencyOffsetHz: 0,
        ),
        mix: _PileupMix(
          interfererGains: <double>[0.794328],
          headroom: 1,
          voice: _PileupVoice(speedSpread: 0.04, timbreDb: 2),
          competitorSnrDb: 26,
        ),
      ),
    ),
  ),
  standard(
    'standard',
    'Standard',
    _DifficultyAudio(
      playbackRate: 1.08,
      noise: _DifficultyNoise(
        target: _SnrTargets(targetSnrDb: 10, snrNoiseDb: 20),
        qrn: _QrnLevel(rate: 1, peakDb: 18),
        interference: <NoiseInterference>{
          NoiseInterference.heterodyneWhistle,
          NoiseInterference.adjacentChannelBabble,
        },
        adjacentBabbleDb: -12,
      ),
      qsb: _DifficultyQsb(depth: 0.10, rate: 0.5),
      pileup: _DifficultyPileup(
        layout: _PileupLayout(
          callers: 2,
          gapRangeMs: (min: 350, max: 600),
          letterGapSamples: 720,
          frequencyOffsetHz: 50,
        ),
        mix: _PileupMix(
          interfererGains: <double>[0.841395, 0.707946],
          headroom: 0.90,
          voice: _PileupVoice(speedSpread: 0.06, timbreDb: 3),
          competitorSnrDb: 10,
        ),
      ),
    ),
  ),
  advanced(
    'advanced',
    'Advanced',
    _DifficultyAudio(
      playbackRate: 1.18,
      noise: _DifficultyNoise(
        target: _SnrTargets(targetSnrDb: 3, snrNoiseDb: 13),
        qrn: _QrnLevel(rate: 2.5, peakDb: 24),
        interference: <NoiseInterference>{
          NoiseInterference.heterodyneWhistle,
          NoiseInterference.mainsHum,
          NoiseInterference.digitalHash,
          NoiseInterference.adjacentChannelBabble,
        },
        adjacentBabbleDb: -8,
      ),
      qsb: _DifficultyQsb(depth: 0.22, rate: 1),
      pileup: _DifficultyPileup(
        layout: _PileupLayout(
          callers: 3,
          gapRangeMs: (min: 250, max: 450),
          letterGapSamples: 960,
          frequencyOffsetHz: 50,
        ),
        mix: _PileupMix(
          interfererGains: <double>[0.841395, 0.749894, 0.707946],
          headroom: 0.80,
          voice: _PileupVoice(speedSpread: 0.07, timbreDb: 4),
          competitorSnrDb: 6,
        ),
      ),
    ),
  );

  new(this.id, this.label, this._audio);

  final String id;
  final String label;
  final _DifficultyAudio _audio;

  double get playbackRate => _audio.playbackRate;

  /// Intended signal-to-noise ratio inside the SSB passband, in dB.
  double get targetSnrDb => _audio.noise.target.targetSnrDb;

  /// In-signal noise floor below the normalised speech RMS, in dB.
  ///
  /// This is a *relative* level, not an absolute PCM amplitude; it is deducted
  /// from the total noise budget instead of being added on top of the bed.
  double get snrNoiseDb => _audio.noise.target.snrNoiseDb;

  /// Average QRN (static crash) rate baked into the noise bed, in bursts per
  /// second. Real HF band noise is not a dead, steady hiss.
  double get qrnRate => _audio.noise.qrn.rate;

  /// QRN crash peak relative to the hiss RMS, in dB.
  double get qrnPeakDb => _audio.noise.qrn.peakDb;

  /// Extra narrow-band interference layers enabled for this difficulty.
  Set<NoiseInterference> get interference => _audio.noise.interference;

  double get qsbDepth => _audio.qsb.depth;
  double get qsbRate => _audio.qsb.rate;

  /// Interfering callers mixed behind the target in pile-up mode.
  int get pileupCallers => _audio.pileup.layout.callers;

  /// Inclusive lower bound for the random gap between consecutive pile-up
  /// callers, in milliseconds after the overall playback speed is applied.
  int get pileupMinGapMs => _audio.pileup.layout.gapRangeMs.min;

  /// Inclusive upper bound for the random gap between consecutive pile-up
  /// callers, in milliseconds after the overall playback speed is applied.
  int get pileupMaxGapMs => _audio.pileup.layout.gapRangeMs.max;

  /// Linear gain of each interferer relative to the target caller.
  ///
  /// The gains are applied after all per-station processing and headroom, so a
  /// frequency shift or resample can never silently turn a -2 dB competitor
  /// into an -8 dB one.
  List<double> get pileupInterfererGains => _audio.pileup.mix.interfererGains;

  /// Fixed linear attenuation applied to every station before mixing.
  ///
  /// Near-simultaneous callers would otherwise reach the peak ceiling and make
  /// the limiter pump the whole mix below the noise bed. The bed is scaled by
  /// the same factor during calibration, so the relative SNR is preserved.
  double get pileupHeadroom => _audio.pileup.mix.headroom;

  /// Per-station speech-rate spread (fraction, e.g. 0.07 = +/-7%).
  double get pileupSpeedSpread => _audio.pileup.mix.voice.speedSpread;

  /// Per-station peaking-EQ tilt around 1.2 kHz, in dB.
  ///
  /// This is the fallback voice-separation cue when the operator pins a single
  /// accent, so every caller still has a distinct timbre.
  double get pileupTimbreDb => _audio.pileup.mix.voice.timbreDb;

  /// Deterministic silence inserted between letters, at 24 kHz.
  ///
  /// Different operators do not read a callsign at the same rhythm; the gap is
  /// a strong streaming cue and costs no extra assets.
  int get pileupLetterGapSamples => _audio.pileup.layout.letterGapSamples;

  /// Small carrier offset applied only to the first interferer, in Hz.
  ///
  /// Large offsets are deliberately avoided: shifting an SSB voice by several
  /// hundred hertz destroys intelligibility and makes down-shifted stations
  /// several dB quieter after the passband filter.
  int get pileupFrequencyOffsetHz => _audio.pileup.layout.frequencyOffsetHz;

  /// Minimum SNR of the weakest competitor above the actual generated bed.
  double get pileupCompetitorSnrDb => _audio.pileup.mix.competitorSnrDb;

  /// Adjacent-channel babble level relative to the hiss, in dB.
  ///
  /// `null` disables the layer. It belongs to the generic interference floor,
  /// never to the question layer and never carries a copyable callsign.
  double? get adjacentBabbleDb => _audio.noise.adjacentBabbleDb;

  /// Bed gain that turns the generated hiss into the requested SNR.
  ///
  /// Derived with the level model of design §5.1:
  ///
  /// ```text
  /// N_total = R_speech * 10^(-SNR/20)
  /// N_clip  = R_speech * 10^(-snrNoiseDb/20)
  /// N_bed   = sqrt(N_total^2 - N_clip^2)
  /// bedGain = N_bed / R_bed
  /// ```
  double get noiseBedGain {
    final totalNoise = referenceSpeechRms * pow(10, -targetSnrDb / 20);
    final clipNoise = referenceSpeechRms * pow(10, -snrNoiseDb / 20);
    final bedNoise = sqrt(
      max(0.0, totalNoise * totalNoise - clipNoise * clipNoise),
    );
    return bedNoise / noiseBedReferenceRms;
  }

  /// RMS the pile-up bed must reach so the weakest competitor keeps
  /// [pileupCompetitorSnrDb] dB above it.
  ///
  /// The actual generated bed contains QRN, whistles, hum, hash and babble, so
  /// the player calibrates against its measured RMS instead of the hiss-only
  /// reference. This getter only defines the target.
  double get pileupDesiredBedRms {
    final weakestGain = pileupInterfererGains.reduce(min) * pileupHeadroom;
    return referenceSpeechRms *
        weakestGain *
        pow(10, -pileupCompetitorSnrDb / 20);
  }

  static TrainingDifficulty fromId(String? id) =>
      TrainingDifficulty.values.firstWhere(
        (difficulty) => difficulty.id == id,
        orElse: () => TrainingDifficulty.standard,
      );
}
