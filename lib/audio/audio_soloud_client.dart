import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_soloud/flutter_soloud.dart';

/// Thin passthrough around [SoLoud.instance] for testability
/// (docs/design/test_coverage_95_design.md §3, Seam #3).
/// Optional position query; fakes need not implement it.
abstract interface class SoLoudPositionClient {
  Duration getPosition(SoundHandle handle);
}

abstract interface class SoLoudClient {
  const factory native() = _NativeSoLoudClient;

  @visibleForTesting
  const factory forSoLoud(SoLoud soloud) = _NativeSoLoudClient;

  bool get isInitialized;

  AudioDeviceState getAudioDeviceState();

  AudioSource setBufferStream({
    required BufferingType bufferingType,
    required double bufferingTimeNeeds,
  });

  void addAudioDataStream(AudioSource source, Uint8List audioChunk);

  void setDataIsEnded(AudioSource source);

  Future<AudioSource> loadMem(String path, Uint8List buffer);

  SoundHandle play(
    AudioSource source, {
    bool looping = false,
    double volume = 1,
  });

  void fadeVolume(SoundHandle handle, double to, Duration time);

  void setVolume(SoundHandle handle, double volume);

  void setPause(SoundHandle handle, {required bool pause});

  Future<void> stop(SoundHandle handle);

  Future<void> disposeSource(AudioSource source);
}

class _NativeSoLoudClient implements SoLoudClient, SoLoudPositionClient {
  const new([this._soloud]);

  final SoLoud? _soloud;

  SoLoud get _instance => _soloud ?? SoLoud.instance;

  @override
  bool get isInitialized => _instance.isInitialized;

  @override
  AudioDeviceState getAudioDeviceState() => _instance.getAudioDeviceState();

  @override
  AudioSource setBufferStream({
    required BufferingType bufferingType,
    required double bufferingTimeNeeds,
  }) => _instance.setBufferStream(
    bufferingType: bufferingType,
    bufferingTimeNeeds: bufferingTimeNeeds,
  );

  @override
  void addAudioDataStream(AudioSource source, Uint8List audioChunk) =>
      _instance.addAudioDataStream(source, audioChunk);

  @override
  void setDataIsEnded(AudioSource source) => _instance.setDataIsEnded(source);

  @override
  Future<AudioSource> loadMem(String path, Uint8List buffer) =>
      _instance.loadMem(path, buffer);

  @override
  SoundHandle play(
    AudioSource source, {
    bool looping = false,
    double volume = 1,
  }) => _instance.play(source, looping: looping, volume: volume);

  @override
  void fadeVolume(SoundHandle handle, double to, Duration time) =>
      _instance.fadeVolume(handle, to, time);

  @override
  void setVolume(SoundHandle handle, double volume) =>
      _instance.setVolume(handle, volume);

  @override
  void setPause(SoundHandle handle, {required bool pause}) =>
      _instance.setPause(handle, pause);

  @override
  Future<void> stop(SoundHandle handle) => _instance.stop(handle);

  @override
  Duration getPosition(SoundHandle handle) => _instance.getPosition(handle);

  @override
  Future<void> disposeSource(AudioSource source) =>
      _instance.disposeSource(source);
}
