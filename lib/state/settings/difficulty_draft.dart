import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ssb_runner/training/difficulty/difficulty_config.dart';

/// Unsaved custom-profile draft shown by the training settings page.
///
/// The draft lives only in memory. It is created by the first edit on an
/// official preset or custom slot and disappears after Apply, Cancel or
/// leaving the page, while the settings store keeps the last saved selection.
final difficultyDraftProvider =
    NotifierProvider<_DifficultyDraftNotifier, DifficultyConfig?>(
      _DifficultyDraftNotifier.new,
    );

class _DifficultyDraftNotifier extends Notifier<DifficultyConfig?> {
  @override
  DifficultyConfig? build() => null;

  /// Applies [change] to the current draft, or to [base] when no draft exists.
  void edit({
    required DifficultyConfig base,
    required DifficultyConfig Function(DifficultyConfig) change,
  }) {
    state = change(state ?? base);
  }

  void clear() {
    state = null;
  }
}
