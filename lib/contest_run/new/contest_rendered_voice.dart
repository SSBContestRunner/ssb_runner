import 'dart:typed_data';

import 'package:ssb_runner/audio/audio_player.dart';

/// One rendered clip together with how the player must treat it.
class RenderedVoice {
  const new({required this.pcm, this.isMyAudio = false, this.isMix = false});

  final Uint8List pcm;

  /// Whether the clip is the operator's own transmission.
  final bool isMyAudio;

  /// Whether the clip is a pile-up mix: already level-normalised and already
  /// carrying its own QSB, so the player must not touch it again.
  final bool isMix;

  /// How the player must treat this clip.
  AudioClipOptions get clip => AudioClipOptions(
    isMyAudio: isMyAudio,
    isLevelNormalized: isMix,
    isQsbApplied: isMix,
  );
}
