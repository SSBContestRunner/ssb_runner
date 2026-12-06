import 'dart:typed_data';

/// Native builds load MP3 clips through the Flutter asset bundle; there is no
/// Voice Pack deployment step outside the web build.
class VoicePackRepository {
  const VoicePackRepository();

  /// No pack manifest exists natively.
  Future<Set<String>?> availableClipPaths() async => null;

  /// Always null: callers fall back to `rootBundle.load`.
  Future<Uint8List?> loadClipBytes(String filePath) async => null;

  /// Nothing to prefetch.
  Future<void> prefetch() async {}
}

const VoicePackRepository voicePackRepository = VoicePackRepository();
