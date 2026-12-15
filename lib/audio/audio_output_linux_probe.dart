import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ssb_runner/audio/audio_alert_state.dart';
import 'package:ssb_runner/audio/audio_output_probe_api.dart';

/// Linux: `pactl`, with `wpctl` as the PipeWire fallback.
///
/// No native code. A missing audio stack (the Debian smoke container) answers
/// `unknown` quietly (design §4.2.2).
class LinuxAudioOutputProbe implements AudioOutputProbe {
  new({
    Future<ProcessResult> Function(String executable, List<String> arguments)?
    runProcess,
    Future<Process> Function(String executable, List<String> arguments)?
    startProcess,
    this.restartDelay = const Duration(seconds: 5),
  }) : _runProcess = runProcess ?? Process.run,
       _startProcess = startProcess ?? Process.start;

  final Future<ProcessResult> Function(
    String executable,
    List<String> arguments,
  )
  _runProcess;
  final Future<Process> Function(String executable, List<String> arguments)
  _startProcess;
  final Duration restartDelay;

  StreamController<void>? _controller;
  Process? _subscribe;
  Timer? _restartTimer;

  @override
  bool get supportsEvents => true;

  @override
  Stream<void> get events {
    final existing = _controller;
    if (existing != null) return existing.stream;

    final controller = StreamController<void>.broadcast(
      onListen: _startSubscribe,
      onCancel: _stopSubscribe,
    );
    _controller = controller;
    return controller.stream;
  }

  @override
  Future<AudioOutputStatus> read() async {
    final pactl = await _readPactl();
    if (pactl != null) return pactl;

    final wpctl = await _readWpctl();
    if (wpctl != null) return wpctl;

    return AudioOutputStatus.unknown;
  }

  @override
  Future<void> dispose() async {
    _restartTimer?.cancel();
    _restartTimer = null;
    final controller = _controller;
    _controller = null;
    await _stopSubscribe();
    await controller?.close();
  }

  Future<AudioOutputStatus?> _readPactl() async {
    // One JSON read instead of three text commands (design §5 I). The extra
    // `info` call only happens when several sinks exist: picking the wrong one
    // would report another device's volume. [_runQuietly] already turns a
    // missing `pactl` into null, so a failed call simply falls back to wpctl.
    final rawSinks = await _runQuietly('pactl', [
      '--format=json',
      'list',
      'sinks',
    ]);
    if (rawSinks == null) return null;
    final sinks = parsePactlSinks(rawSinks);
    if (sinks == null) return null;
    return await _statusForSink(sinks);
  }

  Future<AudioOutputStatus> _statusForSink(List<PactlSink> sinks) async {
    String? defaultName;
    if (sinks.length > 1) {
      final rawInfo = await _runQuietly('pactl', ['--format=json', 'info']);
      defaultName = rawInfo == null ? null : parsePactlDefaultSink(rawInfo);
    }

    final sink = selectPactlSink(sinks, defaultName);
    if (sink == null) {
      // No sink at all, or none of them is the default endpoint: apps cannot
      // play (design P-5).
      return const AudioOutputStatus(
        device: AudioOutputDevice(hasDevice: false),
        source: AudioProbeSource.pactl,
      );
    }

    return AudioOutputStatus(
      device: AudioOutputDevice(hasDevice: true, deviceName: sink.name),
      volume: sink.volume,
      muted: sink.muted,
      source: AudioProbeSource.pactl,
    );
  }

  Future<AudioOutputStatus?> _readWpctl() async {
    // A missing `wpctl` is already null here: the caller reports `unknown`.
    final output = await _runQuietly('wpctl', [
      'get-volume',
      '@DEFAULT_AUDIO_SINK@',
    ]);
    if (output == null) return null;
    return parseWpctlVolume(output);
  }

  Future<String?> _runQuietly(String command, List<String> arguments) async {
    try {
      final result = await _runProcess(command, arguments);
      if (result.exitCode != 0) return null;
      return '${result.stdout}';
    } on ProcessException {
      return null;
    }
  }

  Future<void> _startSubscribe() async {
    if (_subscribe != null) return;

    final Process process;
    try {
      process = await _startProcess('pactl', const ['subscribe']);
    } on ProcessException {
      // No event source: the monitor polls, which is always running anyway.
      return;
    }

    _subscribe = process;
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onSubscribeLine);
    // The stream must be drained or the process blocks on a full pipe.
    unawaited(process.stderr.drain<void>().catchError((_) {}));

    unawaited(
      process.exitCode.then((_) {
        if (!identical(_subscribe, process)) return;
        _subscribe = null;
        _restartTimer?.cancel();
        _restartTimer = Timer(restartDelay, () => unawaited(_startSubscribe()));
      }),
    );
  }

  void _onSubscribeLine(String line) {
    if (!isPactlSinkEvent(line)) return;
    final controller = _controller;
    if (controller != null && !controller.isClosed) controller.add(null);
  }

  Future<void> _stopSubscribe() async {
    _restartTimer?.cancel();
    _restartTimer = null;
    final process = _subscribe;
    _subscribe = null;
    if (process == null) return;
    process.kill();
    await process.exitCode.catchError((_) => -1);
  }
}

/// Whether one `pactl subscribe` line reports a sink change.
///
/// `sink-input` (per-application streams) and `source` (capture) events are
/// ignored: the monitor reads `@DEFAULT_SINK@`, so waking it for those would
/// only cost a subprocess.
bool isPactlSinkEvent(String line) => line.contains('on sink #');

/// One sink from `pactl --format=json list sinks`.
class PactlSink {
  const new({this.name, this.volume, this.muted});

  /// Symbolic name, the same value `pactl info` reports as `default_sink_name`.
  final String? name;

  /// Normalized volume, 0.0–1.0.
  final double? volume;
  final bool? muted;
}

/// Parses `pactl --format=json list sinks`.
///
/// Returns `null` when the text is not the expected JSON array: an older pactl
/// without `--format=json` must fall back to `wpctl` instead of pretending the
/// machine has no device. An empty list really means the server has no sink
/// (design P-5).
List<PactlSink>? parsePactlSinks(String output) {
  final Object? decoded;
  try {
    decoded = jsonDecode(output);
  } on FormatException {
    return null;
  }
  if (decoded is! List) return null;

  return <PactlSink>[for (final entry in decoded) ?_sinkFromJson(entry)];
}

PactlSink? _sinkFromJson(Object? entry) {
  if (entry is! Map) return null;
  final name = entry['name'];
  final muted = entry['mute'];
  return PactlSink(
    name: name is String ? name : null,
    volume: _pactlSinkVolume(entry['volume']),
    muted: muted is bool ? muted : null,
  );
}

/// Picks the sink apps play through.
///
/// A single sink is the default by definition; with several, the server's
/// `default_sink_name` must match one of them. `null` means there is no usable
/// default endpoint, which the probe reports as `hasDevice == false`
/// (design P-5).
PactlSink? selectPactlSink(List<PactlSink> sinks, String? defaultSinkName) {
  if (sinks.isEmpty) return null;
  if (sinks.length == 1) return sinks.single;
  if (defaultSinkName == null) return null;
  for (final sink in sinks) {
    if (sink.name == defaultSinkName) return sink;
  }
  return null;
}

/// Reads the first channel of a pactl volume object.
///
/// The wire value is a Pascal volume: `65536` is 100%.
double? _pactlSinkVolume(Object? raw) {
  if (raw is! Map) return null;
  for (final channel in raw.values) {
    if (channel is! Map) continue;
    final value = channel['value'];
    if (value is num) return (value / 65536).clamp(0.0, 1.0);
  }
  return null;
}

/// Parses `default_sink_name` from `pactl --format=json info`.
///
/// `null` covers both an unparsable reply and a server that has no default
/// sink: the probe treats the latter as "no output device" (design P-5).
String? parsePactlDefaultSink(String output) {
  final Object? decoded;
  try {
    decoded = jsonDecode(output);
  } on FormatException {
    return null;
  }
  if (decoded is! Map) return null;
  final name = decoded['default_sink_name'];
  return name is String && name.isNotEmpty ? name : null;
}

/// Parses `wpctl get-volume` (`Volume: 0.65`, optionally `[MUTED]`).
AudioOutputStatus parseWpctlVolume(String output) {
  final volumeMatch = RegExp(
    r'Volume:\s*([0-9.]+)',
    caseSensitive: false,
  ).firstMatch(output);
  final volume = volumeMatch == null
      ? null
      : double.tryParse(volumeMatch.group(1)!)?.clamp(0.0, 1.0);

  return AudioOutputStatus(
    device: const AudioOutputDevice(hasDevice: true),
    volume: volume,
    // Without a volume the mute marker proves nothing usable, so it stays
    // unknown too instead of claiming the output is fine.
    muted: volume == null ? null : output.toUpperCase().contains('[MUTED]'),
    source: AudioProbeSource.wpctl,
  );
}
