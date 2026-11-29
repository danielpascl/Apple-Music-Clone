import 'dart:async';

import 'package:flutter/services.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

/// A minimal in-memory `just_audio` platform for headless playback tests.
///
/// The Dart-side player still runs its real queue/sequence logic; only the
/// native layer is replaced. Every event the real player needs to advance a
/// load (`ready` state after `load`/`seek`) is emitted here, so the harness can
/// observe the exact sequence the player would send to Android/iOS.
class FakeJustAudioPlatform extends JustAudioPlatform {
  final players = <String, FakeAudioPlayerPlatform>{};

  /// When true, players created after this flag is set reject every
  /// `concatenatingInsertAll`, simulating a native insert failure.
  bool failInserts = false;

  /// When true, the next `load` throws, simulating a native source failure.
  bool failLoads = false;

  /// Total loads issued across all platform instances.
  ///
  /// `just_audio` replaces its native player after a failed load, so tracking
  /// the count here (rather than on one player) keeps retry assertions valid.
  int totalLoadCalls = 0;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    final player = FakeAudioPlayerPlatform(
      request.id,
      onLoad: () => totalLoadCalls++,
    )
      ..failInserts = failInserts
      ..failLoads = failLoads;
    players[request.id] = player;
    return player;
  }

  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest request) async {
    players.remove(request.id);
    return DisposePlayerResponse();
  }

  FakeAudioPlayerPlatform? playerById(String id) => players[id];

  void setFailInserts(bool value) {
    failInserts = value;
    for (final p in players.values) {
      p.failInserts = value;
    }
  }

  void setFailLoads(bool value) {
    failLoads = value;
    for (final p in players.values) {
      p.failLoads = value;
    }
  }
}

class FakeAudioPlayerPlatform extends AudioPlayerPlatform {
  FakeAudioPlayerPlatform(super.id, {void Function()? onLoad})
    : _onLoad = onLoad;

  final void Function()? _onLoad;

  final _events = StreamController<PlaybackEventMessage>.broadcast();

  /// Child IDs reported by the platform after the last `load` / inserts.
  final children = <String>[];

  /// Every `load` / `seek` target index, in the order the player issued them.
  final indices = <int?>[];

  int currentIndex = 0;
  Duration position = Duration.zero;
  int insertCalls = 0;
  int loadCalls = 0;
  int playCalls = 0;
  int pauseCalls = 0;
  int? nextChildCount;

  /// When set, `concatenatingInsertAll` throws like a native insert failure
  /// would, without touching [children].
  bool failInserts = false;

  /// When set, the next `load` throws like a native source failure, without
  /// touching [children].
  bool failLoads = false;

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  void emitCompleted() {
    position = const Duration(minutes: 3);
    emit(state: ProcessingStateMessage.completed);
  }

  void emit({ProcessingStateMessage state = ProcessingStateMessage.ready}) {
    if (_events.isClosed) return;
    _events.add(
      PlaybackEventMessage(
        processingState: state,
        updateTime: DateTime.now(),
        updatePosition: position,
        bufferedPosition: Duration.zero,
        duration: const Duration(minutes: 3),
        icyMetadata: null,
        currentIndex: children.isEmpty ? null : currentIndex,
        androidAudioSessionId: null,
      ),
    );
  }

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    loadCalls++;
    _onLoad?.call();
    if (failLoads) {
      throw PlatformException(code: 'load_failed');
    }
    final source = request.audioSourceMessage;
    children
      ..clear()
      ..addAll(
        source is ConcatenatingAudioSourceMessage
            ? source.children.map((child) => child.id)
            : [source.id],
      );
    currentIndex = request.initialIndex ?? 0;
    position = request.initialPosition ?? Duration.zero;
    indices.add(currentIndex);
    emit();
    return LoadResponse(duration: const Duration(minutes: 3));
  }

  @override
  Future<ConcatenatingInsertAllResponse> concatenatingInsertAll(
    ConcatenatingInsertAllRequest request,
  ) async {
    insertCalls++;
    if (failInserts) {
      throw PlatformException(code: 'insert_failed');
    }
    children.insertAll(
      request.index.clamp(0, children.length),
      request.children.map((child) => child.id),
    );
    nextChildCount = children.length;
    emit();
    return ConcatenatingInsertAllResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    if (request.index != null) {
      currentIndex = request.index!.clamp(0, children.length - 1);
    }
    position = request.position ?? Duration.zero;
    indices.add(request.index);
    emit();
    return SeekResponse();
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    playCalls++;
    emit();
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    pauseCalls++;
    emit();
    return PauseResponse();
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async =>
      SetVolumeResponse();

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async =>
      SetSpeedResponse();

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async =>
      SetLoopModeResponse();

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async =>
      SetShuffleModeResponse();

  @override
  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
      setAutomaticallyWaitsToMinimizeStalling(
        SetAutomaticallyWaitsToMinimizeStallingRequest request,
      ) async =>
          SetAutomaticallyWaitsToMinimizeStallingResponse();

  @override
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(
    SetAndroidAudioAttributesRequest request,
  ) async =>
      SetAndroidAudioAttributesResponse();

  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async {
    await _events.close();
    return DisposeResponse();
  }
}
