import 'package:material_ui/material_ui.dart';
import 'package:ssb_runner/audio/audio_alert_state.dart';
import 'package:ssb_runner/audio/audio_output_monitor.dart';
import 'package:ssb_runner/audio/audio_output_probe.dart';
import 'package:ssb_runner/l10n/generated/app_localizations.dart';
import 'package:ssb_runner/ui/main_page/audio_status_badge.dart';

/// Blocking pre-flight check in front of RUN (design §5 E1).
///
/// Returns true when the session may start. Every abnormal state blocks; only
/// a low volume can be dismissed permanently through the injected
/// [onDisableLowVolumeWarning] callback (decision D5).
Future<bool> confirmAudioPreflight({
  required BuildContext context,
  required AudioOutputMonitor monitor,
  required bool lowVolumeWarningEnabled,
  VoidCallback? onDisableLowVolumeWarning,
}) async {
  final reason = monitor.snapshot.value.reason;
  if (reason == AudioAlertReason.none) return true;
  if (reason == AudioAlertReason.low && !lowVolumeWarningEnabled) {
    return true;
  }

  final result = await showDialog<bool>(
    context: context,
    builder: (_) => _AudioPreflightDialog(
      monitor: monitor,
      onDisableLowVolumeWarning: onDisableLowVolumeWarning,
    ),
  );
  return result ?? false;
}

class _AudioPreflightDialog extends StatefulWidget {
  const new({required this.monitor, this.onDisableLowVolumeWarning});

  final AudioOutputMonitor monitor;
  final VoidCallback? onDisableLowVolumeWarning;

  @override
  State<_AudioPreflightDialog> createState() => _AudioPreflightDialogState();
}

class _AudioPreflightDialogState extends State<_AudioPreflightDialog> {
  bool _dontAskLowVolume = false;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    widget.monitor.snapshot.addListener(_onSnapshotChanged);
  }

  @override
  void dispose() {
    widget.monitor.snapshot.removeListener(_onSnapshotChanged);
    super.dispose();
  }

  /// A successful re-check resolves the block, so the session can start.
  void _onSnapshotChanged() {
    if (_closed || widget.monitor.snapshot.value.hasAlert) return;
    _closed = true;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<AudioMonitorSnapshot>(
        valueListenable: widget.monitor.snapshot,
        builder: (context, snapshot, _) => _buildDialog(context, snapshot),
      );

  Widget _buildDialog(BuildContext context, AudioMonitorSnapshot snapshot) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final isLow = snapshot.reason == AudioAlertReason.low;

    return AlertDialog(
      icon: Icon(audioAlertIcon(snapshot.reason), color: scheme.error),
      title: Text(audioAlertTooltip(l10n, snapshot)),
      content: _buildContent(context, l10n, snapshot, isLow: isLow),
      actions: _buildActions(context, l10n, snapshot),
    );
  }

  Widget _buildContent(
    BuildContext context,
    AppLocalizations l10n,
    AudioMonitorSnapshot snapshot, {
    required bool isLow,
  }) {
    final volume = snapshot.volume;
    final deviceName = snapshot.deviceName;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (volume != null) Text(l10n.audioBadgeVolumeLabel(_percent(volume))),
        if (deviceName != null)
          Text(deviceName, style: Theme.of(context).textTheme.bodySmall),
        if (isLow)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _dontAskLowVolume,
            title: Text(l10n.audioPreflightDontAskLowVolume),
            onChanged: (value) {
              setState(() => _dontAskLowVolume = value ?? false);
            },
          ),
      ],
    );
  }

  List<Widget> _buildActions(
    BuildContext context,
    AppLocalizations l10n,
    AudioMonitorSnapshot snapshot,
  ) {
    final isLow = snapshot.reason == AudioAlertReason.low;
    final isEngineDown = snapshot.reason == AudioAlertReason.engineDown;
    return [
      if (!isEngineDown)
        TextButton(
          onPressed: openSystemSoundSettings,
          child: Text(l10n.audioBadgeOpenSoundSettings),
        ),
      TextButton(
        onPressed: () => widget.monitor.refresh(),
        child: Text(
          isEngineDown ? l10n.audioPreflightRetry : l10n.audioPreflightRecheck,
        ),
      ),
      FilledButton(
        onPressed: () => _startAnyway(context, isLow: isLow),
        child: Text(l10n.audioPreflightStartAnyway),
      ),
    ];
  }

  void _startAnyway(BuildContext context, {required bool isLow}) {
    if (isLow && _dontAskLowVolume) {
      widget.onDisableLowVolumeWarning?.call();
    }
    _closed = true;
    Navigator.of(context).pop(true);
  }

  static int _percent(double volume) => (volume * 100).round();
}
