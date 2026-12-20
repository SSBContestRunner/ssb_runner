import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:ssb_runner/audio/audio_engine.dart';

/// In-memory [AudioSource] fake for testing [SoLoudAudioEngine] without FFI.
class FakeAudioSource implements AudioSource {
  new({this.label = 'source'});

  final String label;
  final StreamController<void> _finished = StreamController<void>.broadcast();
  final Set<SoundHandle> _handles = <SoundHandle>{};

  final List<Uint8List> streamedChunks = <Uint8List>[];
  bool ended = false;
  bool disposed = false;

  @override
  UnmodifiableSetView<SoundHandle> get handles =>
      UnmodifiableSetView<SoundHandle>(_handles);

  @override
  Stream<void> get allInstancesFinished => _finished.stream;

  void addHandle(SoundHandle handle) => _handles.add(handle);

  void removeHandle(SoundHandle handle) => _handles.remove(handle);

  void emitFinished() {
    if (!_finished.isClosed) {
      _finished.add(null);
    }
  }

  Future<void> close() async {
    if (!_finished.isClosed) {
      await _finished.close();
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Recorded `play` invocation on [FakeSoLoudClient].
class PlayCall {
  const new({
    required this.source,
    required this.handle,
    required this.looping,
    required this.volume,
  });

  final FakeAudioSource source;
  final SoundHandle handle;
  final bool looping;
  final double volume;
}

/// Recorded `fadeVolume` invocation on [FakeSoLoudClient].
class FadeVolumeCall {
  const new({required this.handle, required this.to, required this.time});

  final SoundHandle handle;
  final double to;
  final Duration time;
}

/// In-memory [SoLoudClient] fake with fault injection and call logs.
class FakeSoLoudClient implements SoLoudClient, SoLoudPositionClient {
  @override
  bool isInitialized = true;

  AudioDeviceState deviceState = AudioDeviceState.started;
  bool throwOnGetDeviceState = false;

  bool allocateVoiceOnPlay = true;
  bool throwOnPlay = false;
  bool throwOnAddAudioData = false;
  bool throwOnSetDataIsEnded = false;
  bool throwOnLoadMem = false;
  bool throwOnFadeVolume = false;
  bool throwOnSetVolume = false;
  bool throwOnStop = false;
  bool throwOnDisposeSource = false;
  Duration position = const Duration(seconds: 1);
  bool throwOnGetPosition = false;

  Future<FakeAudioSource> Function(String path, Uint8List buffer)? onLoadMem;

  int _nextHandleId = 1;
  int _nextSourceId = 1;

  final List<FakeAudioSource> createdSources = <FakeAudioSource>[];
  final List<({String path, Uint8List buffer, FakeAudioSource source})>
  loadedMem = <({String path, Uint8List buffer, FakeAudioSource source})>[];
  final List<PlayCall> playCalls = <PlayCall>[];
  final List<FadeVolumeCall> fadeVolumeCalls = <FadeVolumeCall>[];
  final List<({SoundHandle handle, double volume})> setVolumeCalls =
      <({SoundHandle handle, double volume})>[];
  final List<({SoundHandle handle, bool pause})> setPauseCalls =
      <({SoundHandle handle, bool pause})>[];
  final List<SoundHandle> stoppedHandles = <SoundHandle>[];
  final List<FakeAudioSource> disposedSources = <FakeAudioSource>[];

  @override
  AudioDeviceState getAudioDeviceState() {
    if (throwOnGetDeviceState) {
      throw StateError('device state failed');
    }
    return deviceState;
  }

  @override
  AudioSource setBufferStream({
    required BufferingType bufferingType,
    required double bufferingTimeNeeds,
  }) {
    final source = FakeAudioSource(label: 'stream-${_nextSourceId++}');
    createdSources.add(source);
    return source;
  }

  @override
  void addAudioDataStream(AudioSource source, Uint8List audioChunk) {
    if (throwOnAddAudioData) {
      throw StateError('addAudioDataStream failed');
    }
    (source as FakeAudioSource).streamedChunks.add(audioChunk);
  }

  @override
  void setDataIsEnded(AudioSource source) {
    if (throwOnSetDataIsEnded) {
      throw StateError('setDataIsEnded failed');
    }
    (source as FakeAudioSource).ended = true;
  }

  @override
  Future<AudioSource> loadMem(String path, Uint8List buffer) async {
    if (throwOnLoadMem) {
      throw StateError('loadMem failed');
    }
    final loader = onLoadMem;
    final source = loader != null
        ? await loader(path, buffer)
        : FakeAudioSource(label: 'mem-${_nextSourceId++}');
    createdSources.add(source);
    loadedMem.add((path: path, buffer: buffer, source: source));
    return source;
  }

  @override
  SoundHandle play(
    AudioSource source, {
    bool looping = false,
    double volume = 1,
  }) {
    if (throwOnPlay) {
      throw StateError('play failed');
    }
    final fakeSource = source as FakeAudioSource;
    final handle = SoundHandle(_nextHandleId++);
    if (allocateVoiceOnPlay) {
      fakeSource.addHandle(handle);
    }
    playCalls.add(
      PlayCall(
        source: fakeSource,
        handle: handle,
        looping: looping,
        volume: volume,
      ),
    );
    return handle;
  }

  @override
  void fadeVolume(SoundHandle handle, double to, Duration time) {
    if (throwOnFadeVolume) {
      throw StateError('fadeVolume failed');
    }
    fadeVolumeCalls.add(FadeVolumeCall(handle: handle, to: to, time: time));
  }

  @override
  void setVolume(SoundHandle handle, double volume) {
    if (throwOnSetVolume) {
      throw StateError('setVolume failed');
    }
    setVolumeCalls.add((handle: handle, volume: volume));
  }

  @override
  void setPause(SoundHandle handle, {required bool pause}) {
    setPauseCalls.add((handle: handle, pause: pause));
  }

  @override
  Duration getPosition(SoundHandle handle) {
    if (throwOnGetPosition) {
      throw StateError('getPosition failed');
    }
    return position;
  }

  @override
  Future<void> stop(SoundHandle handle) async {
    if (throwOnStop) {
      throw StateError('stop failed');
    }
    stoppedHandles.add(handle);
    for (final source in createdSources) {
      source.removeHandle(handle);
    }
  }

  @override
  Future<void> disposeSource(AudioSource source) async {
    if (throwOnDisposeSource) {
      throw StateError('disposeSource failed');
    }
    final fakeSource = source as FakeAudioSource..disposed = true;
    disposedSources.add(fakeSource);
    await fakeSource.close();
  }

  Future<void> closeAllSources() async {
    for (final source in createdSources) {
      await source.close();
    }
  }
}
