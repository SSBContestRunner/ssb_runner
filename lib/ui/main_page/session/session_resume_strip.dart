import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/state/contest_providers.dart';
import 'package:ssb_runner/ui/theme/app_theme.dart';

/// 3-2-1 resume window. Replaces the primary button, announces the countdown,
/// and can be skipped to resume immediately.
///
/// A single row keeps the strip shorter than the two-line variant it used to
/// have: the hint moves to the tooltip and the semantics hint instead of
/// occupying a second line, so the session body never has to scroll while the
/// countdown runs.
class SessionResumeStrip extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<SessionResumeStrip> createState() => _SessionResumeStripState();
}

class _SessionResumeStripState extends ConsumerState<SessionResumeStrip> {
  static const _startSeconds = 3;

  int _seconds = _startSeconds;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_seconds <= 1) {
        timer.cancel();
        _ticker = null;
        _complete();
        return;
      }
      if (!mounted) return;
      setState(() => _seconds -= 1);
    });
  }

  void _complete() {
    if (!mounted) return;
    ref.read(contestManagerProvider).completeResume();
  }

  void _skip() {
    _ticker?.cancel();
    _ticker = null;
    _complete();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final foreground = scheme.onTertiaryContainer;

    final countdown = Tooltip(
      message: l10n.resumeHint,
      child: Semantics(
        hint: l10n.resumeHint,
        child: Text(
          l10n.resumeCountdown(_seconds),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleSmall
              ?.copyWith(fontWeight: FontWeight.w600, color: foreground),
        ),
      ),
    );

    final row = Row(
      children: [
        Text(
          '$_seconds',
          style: AppDataText.style(
            context,
            fontSize: 26,
            color: foreground,
            metrics: const AppDataTextMetrics(
              fontWeight: FontWeight.w700,
              height: 28 / 26,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(child: countdown),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: foreground,
            padding: const EdgeInsets.symmetric(horizontal: 2),
            minimumSize: const Size(0, 28),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w600,
              decoration: TextDecoration.underline,
            ),
          ),
          onPressed: _skip,
          child: Text(l10n.resumeSkip),
        ),
      ],
    );

    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        key: const Key('resumeStrip'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: scheme.tertiaryContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: row,
      ),
    );
  }
}
