import 'package:ssb_runner/update/update_version.dart';

/// User-selectable update channel.
///
/// The default `stable` only accepts stable releases; `preview` additionally
/// accepts alpha prereleases. Beta and rc tags are excluded from both.
enum UpdateChannel {
  stable('stable'),
  preview('preview');

  new(this.id);

  final String id;

  bool accepts(ReleaseKind kind) => switch (kind) {
    ReleaseKind.stable => true,
    ReleaseKind.alpha => this == UpdateChannel.preview,
    ReleaseKind.beta || ReleaseKind.rc => false,
  };
}

/// Parses a persisted channel id, defaulting to [UpdateChannel.stable].
UpdateChannel parseUpdateChannel(String? raw) {
  for (final channel in UpdateChannel.values) {
    if (channel.id == raw) {
      return channel;
    }
  }
  return UpdateChannel.stable;
}
