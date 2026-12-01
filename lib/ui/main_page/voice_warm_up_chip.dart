import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';

/// Small non-blocking chip shown while the first voice clips are downloaded.
///
/// The warm-up starts with the run and must not delay the first question, so
/// this is feedback rather than a modal or a full-screen loader.
class VoiceWarmUpChip extends StatelessWidget {
  const VoiceWarmUpChip({super.key});

  @override
  Widget build(BuildContext context) {
    final loader = context.read<AudioLoader>();
    final scheme = Theme.of(context).colorScheme;

    return ValueListenableBuilder<bool>(
      valueListenable: loader.warmingUp,
      builder: (context, warming, _) {
        if (!warming) {
          return const SizedBox.shrink();
        }
        return Positioned(
          top: 72,
          right: 20,
          child: IgnorePointer(
            child: Material(
              color: scheme.secondaryContainer,
              elevation: 2,
              borderRadius: BorderRadius.circular(999),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: scheme.onSecondaryContainer,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      AppLocalizations.of(context).voicePackageLoading,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: scheme.onSecondaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
