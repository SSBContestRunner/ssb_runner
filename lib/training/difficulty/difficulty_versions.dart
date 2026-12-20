/// Behavior versions kept apart on purpose: each one can be bumped without
/// touching the others, and every one of them is part of the training
/// fingerprint so a changed behavior can never reuse an old snapshot unseen.
abstract final class DifficultyVersions {
  /// Schema version of stored difficulty configurations.
  static const int schema = 1;

  /// Version of the tier-to-physical-parameter mapping.
  static const int mapping = 1;

  /// Version of the DSP chain that shapes incoming audio.
  static const int dsp = 1;

  /// Legacy shared random streams kept by the three baseline presets so
  /// their audio stays byte-identical to previously released builds.
  static const int legacyRandomStreams = 1;

  /// Version of the per-layer random stream derivation used by custom configs.
  static const int randomStreams = 2;

  /// Version of the noise-bed PCM renderer.
  static const int bedAlgorithm = 1;

  /// Version of the pile-up timing scheduler.
  static const int timingAlgorithm = 1;

  /// Whether the current versions still match the v1 share protocol semantics.
  /// v1 links only carry an official preset id, so they are only sent while the
  /// mapping, DSP, schema and timing behaviour stay compatible.
  static bool get supportsLegacyShare =>
      schema == 1 && mapping == 1 && dsp == 1 && timingAlgorithm == 1;
}
