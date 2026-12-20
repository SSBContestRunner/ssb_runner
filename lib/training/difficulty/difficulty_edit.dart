import 'package:ssb_runner/training/difficulty/difficulty_config.dart';
import 'package:ssb_runner/training/difficulty/difficulty_effect.dart';
import 'package:ssb_runner/training/difficulty/difficulty_mapping.dart';
import 'package:ssb_runner/training/difficulty/difficulty_pileup.dart';

/// Stable ids of the optional effects the editor can toggle.
enum DifficultyEffectId {
  qsb,
  offset,
  variation,
  qrn,
  whistle,
  cw,
  rtty,
  speech,
  adjacent,
  leak,
  splatter,
  volume,
  pace,
  tone,
  frequency;

  bool get isAdjacentChild => this == leak || this == splatter;
}

/// Pure edits on a [DifficultyConfig] used by the custom-profile editor.

DifficultyConfig editSpeedPercent(DifficultyConfig config, int value) =>
    config.copyWith(
      incoming: config.incoming.copyWith(
        voice: config.incoming.voice.copyWith(
          speedPercent: value.clamp(
            DifficultyMapping.minSpeedPercent,
            DifficultyMapping.maxSpeedPercent,
          ),
        ),
      ),
    );

DifficultyConfig editTargetSnrDb(DifficultyConfig config, int value) =>
    config.copyWith(
      incoming: config.incoming.copyWith(
        noise: config.incoming.noise.copyWith(
          targetSnrDb: value.clamp(
            DifficultyMapping.minSnrDb,
            DifficultyMapping.maxSnrDb,
          ),
        ),
      ),
    );

DifficultyConfig editReceiverHiss(
  DifficultyConfig config, {
  required bool enabled,
}) => config.copyWith(
  incoming: config.incoming.copyWith(
    noise: config.incoming.noise.copyWith(receiverHiss: enabled),
  ),
);

DifficultyConfig editInSignalNoise(
  DifficultyConfig config, {
  required bool enabled,
}) => config.copyWith(
  incoming: config.incoming.copyWith(
    noise: config.incoming.noise.copyWith(inSignalNoise: enabled),
  ),
);

DifficultyConfig editCompression(
  DifficultyConfig config,
  DifficultyTier tier,
) => config.copyWith(
  incoming: config.incoming.copyWith(
    voice: config.incoming.voice.copyWith(compression: tier),
  ),
);

DifficultyConfig editStageHints(
  DifficultyConfig config, {
  required bool enabled,
}) => config.copyWith(incoming: config.incoming.copyWith(stageHints: enabled));

DifficultyConfig editStations(DifficultyConfig config, int value) =>
    config.copyWith(
      pileup: config.pileup.copyWith(
        layout: config.pileup.layout.copyWith(
          stations: value.clamp(
            DifficultyMapping.minStations,
            DifficultyMapping.maxStations,
          ),
        ),
      ),
    );

DifficultyConfig editOverlap(DifficultyConfig config, PileupOverlap value) =>
    config.copyWith(
      pileup: config.pileup.copyWith(
        layout: config.pileup.layout.copyWith(overlap: value),
      ),
    );

DifficultyConfig editWeakestSnrDb(DifficultyConfig config, int value) =>
    config.copyWith(
      pileup: config.pileup.copyWith(
        layout: config.pileup.layout.copyWith(
          weakestSnrDb: value.clamp(
            DifficultyMapping.minWeakestSnrDb,
            DifficultyMapping.maxWeakestSnrDb,
          ),
        ),
      ),
    );
