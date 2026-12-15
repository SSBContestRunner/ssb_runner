import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/audio/accent_policy.dart';
import 'package:ssb_runner/audio/audio_check_service.dart';
import 'package:ssb_runner/audio/audio_loader.dart';
import 'package:ssb_runner/l10n/domain_l10n.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/platform/capabilities.dart';
import 'package:ssb_runner/state/settings_providers.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_arming.dart';
import 'package:ssb_runner/ui/main_page/settings/settings_controls.dart';
import 'package:toastification/toastification.dart';

/// Third settings page: volume, output checks and incoming audio.
class SettingsAudioPanel extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final options = ref.watch(trainingOptionsProvider);
    final enabled = !isSettingsLockedByRun(ref);
    final percent = (options.volume * 100).round();

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsSectionTitle(text: l10n.volumeLabel(percent)),
          const SizedBox(height: 6),
          Semantics(
            label: l10n.volumeSemantics,
            value: l10n.volumeValue(percent),
            child: Row(
              children: [
                Icon(
                  Icons.volume_up_outlined,
                  size: 20,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Slider(
                    value: options.volume,
                    min: 0.2,
                    max: 1.2,
                    divisions: 10,
                    label: l10n.volumeLabel(percent),
                    onChanged: enabled
                        ? (value) =>
                              ref.read(settingsStateProvider.notifier).volume =
                                  value
                        : null,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _AudioTestToneRow(enabled: enabled),
          if (PlatformCapabilities.supportsAudioOutputMonitoring) ...[
            const SizedBox(height: 4),
            _LowVolumeWarningSwitch(enabled: enabled),
          ],
          const SizedBox(height: 16),
          _AccentMenuSection(enabled: enabled),
          const SizedBox(height: 4),
          Text(
            l10n.incomingAccentAutoHint,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          _PhonicMenuSection(enabled: enabled),
        ],
      ),
    );
  }
}

/// Incoming accent dropdown; locked while a replay or challenge is armed.
class _AccentMenuSection extends ConsumerWidget {
  const new({required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final options = ref.watch(trainingOptionsProvider);
    final snapshot = ref.watch(settingsStateProvider);
    final accentLocked =
        snapshot.pendingReplay != null || snapshot.pendingChallenge != null;

    return settingsMenu<IncomingAccent>(
      spec: (
        enabled: enabled && !accentLocked,
        label: l10n.incomingAccentFieldLabel,
        value: options.incomingAccent,
        options: IncomingAccent.values
            .map(
              (it) => SettingsSelectOption(
                value: it,
                label: l10n.incomingAccentLabel(it),
              ),
            )
            .toList(),
        onSelected: (value) =>
            ref.read(settingsStateProvider.notifier).setIncomingAccent(value),
      ),
    );
  }
}

/// Phonic spelling of the incoming callsigns.
class _PhonicMenuSection extends ConsumerWidget {
  const new({required this.enabled});

  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final options = ref.watch(trainingOptionsProvider);

    return settingsMenu<PhonicType>(
      spec: (
        enabled: enabled,
        label: l10n.phonicTypeFieldLabel,
        value: options.phonicType,
        options: [
          SettingsSelectOption(
            value: PhonicType.standard,
            label: l10n.phonicStandard,
          ),
          SettingsSelectOption(
            value: PhonicType.location,
            label: l10n.phonicLocation,
          ),
          SettingsSelectOption(
            value: PhonicType.mixed,
            label: l10n.phonicMixed,
          ),
        ],
        onSelected: (value) =>
            ref.read(settingsStateProvider.notifier).setPhonic(value),
      ),
    );
  }
}

class _AudioTestToneRow extends StatefulWidget {
  const new({required this.enabled});

  final bool enabled;

  @override
  State<_AudioTestToneRow> createState() => _AudioTestToneRowState();
}

/// Manual check that the output is actually audible.
///
/// It covers the blind spots the OS cannot report (HDMI routing, a powered-off
/// Bluetooth speaker, a speaker knob at zero) but leaves the judgement to the
/// operator: no dialog, no effect on a running session (design §5 E2).
class _AudioTestToneRowState extends State<_AudioTestToneRow> {
  final AudioCheckService _service = AudioCheckService();
  bool _playing = false;

  Future<void> _play() async {
    setState(() => _playing = true);
    final played = await _service.play();
    if (!mounted) return;
    setState(() => _playing = false);
    if (played) return;

    final l10n = AppLocalizations.of(context);
    toastification.show(
      title: Text(l10n.audioTestToneFailed),
      autoCloseDuration: const Duration(seconds: 4),
      type: ToastificationType.error,
      style: ToastificationStyle.fillColored,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final enabled = widget.enabled && !_playing;
    // Both labels are resolved on every build: the row only flips between the
    // idle hint and the "playing" hint while the sample runs.
    final playingLabel = l10n.audioTestTonePlaying;
    final idleLabel = l10n.audioTestToneSubtitle;

    return SettingsListRow(
      content: (
        icon: Icons.hearing_outlined,
        title: l10n.audioTestToneTitle,
        subtitle: _playing ? playingLabel : idleLabel,
      ),
      onTap: enabled ? _play : null,
    );
  }
}

class _LowVolumeWarningSwitch extends ConsumerStatefulWidget {
  const new({required this.enabled});

  final bool enabled;

  @override
  ConsumerState<_LowVolumeWarningSwitch> createState() =>
      _LowVolumeWarningSwitchState();
}

class _LowVolumeWarningSwitchState
    extends ConsumerState<_LowVolumeWarningSwitch> {
  late bool _value = ref
      .read(settingsStateProvider.notifier)
      .audioPreflightLowVolumeWarning;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Opacity(
      opacity: widget.enabled ? 1 : 0.38,
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: _value,
        title: Text(
          l10n.audioPreflightLowVolumeWarningLabel,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        subtitle: Text(l10n.audioPreflightLowVolumeWarningHint),
        onChanged: widget.enabled
            ? (value) {
                ref
                        .read(settingsStateProvider.notifier)
                        .audioPreflightLowVolumeWarning =
                    value;
                setState(() => _value = value);
              }
            : null,
      ),
    );
  }
}
