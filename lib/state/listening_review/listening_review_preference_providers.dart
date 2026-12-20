import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/settings/app_settings.dart';
import 'package:ssb_runner/state/app_providers.dart';
import 'package:ssb_runner/training/listening_review/replay_content.dart';

/// Last replay content chosen by the operator (shared by detail pages).
final reviewReplayContentProvider =
    NotifierProvider<_ReviewReplayContentNotifier, ReplayContent>(
      _ReviewReplayContentNotifier.new,
    );

class _ReviewReplayContentNotifier extends Notifier<ReplayContent> {
  @override
  ReplayContent build() => ref.read(appSettingsProvider).lastReplayContent;

  void select(ReplayContent content) {
    ref.read(appSettingsProvider).lastReplayContent = content;
    state = content;
  }
}
