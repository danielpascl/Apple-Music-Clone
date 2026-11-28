import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';

import '../models/collection.dart';
import '../models/song.dart';
import 'player_controller.dart';
import 'yt_audio_source.dart';

/// What the media session is allowed to read from the app.
///
/// Kept abstract so the browse tree can be exercised in tests without the real
/// stores, and so the handler never grows a dependency on any of them.
abstract class AriaMediaLibrary {
  List<Song> get favourites;
  List<Song> get recents;
  List<Collection> get albums;
  List<Collection> get playlists;
  List<Song> get downloads;

  /// Resolves the tracks of [collection], fetching them if the saved copy is
  /// only a header.
  Future<List<Song>> songsOf(Collection collection);

  Future<List<Song>> search(String query);
}

/// Exposes Aria to the Android media session: the notification, the lock
/// screen, Bluetooth controls and Android Auto.
///
/// It is a one-way mirror of [PlayerController] — the controller stays the only
/// owner of the [AudioPlayer], so the crossfade ramp, the sleep-timer fade and
/// the 240 ms position throttle all keep working. Commands arriving from the
/// session are routed back into the controller; nothing here touches the
/// player directly.
class AriaAudioHandler extends BaseAudioHandler with SeekHandler {
  PlayerController? _controller;
  AriaMediaLibrary? _library;
  VoidCallback? _listener;

  final _known = <String, Song>{};
  String _queueSignature = '';
  String _stateSignature = '';
  DateTime _lastStateAt = DateTime.fromMillisecondsSinceEpoch(0);

  static const _recentsId = 'aria:recents';
  static const _favouritesId = 'aria:favourites';
  static const _downloadsId = 'aria:downloads';
  static const _albumsId = 'aria:albums';
  static const _playlistsId = 'aria:playlists';
  static const _albumPrefix = 'aria:album:';
  static const _playlistPrefix = 'aria:playlist:';

  /// Position updates are projected from `updateTime`, so a coarse interval is
  /// enough and keeps platform-channel traffic low.
  static const _stateInterval = Duration(milliseconds: 900);

  bool get isAttached => _controller != null;

  /// Starts mirroring [controller]. Called from the app's `initState`, which
  /// runs after [AudioService.init] has already built this handler.
  void attach(PlayerController controller, AriaMediaLibrary library) {
    detach();
    _controller = controller;
    _library = library;
    _listener = () => _publish();
    controller.addListener(_listener!);
    _publish(force: true);
  }

  void detach() {
    final listener = _listener;
    if (listener != null) _controller?.removeListener(listener);
    _listener = null;
    _controller = null;
    _library = null;
    _known.clear();
    _queueSignature = '';
    _stateSignature = '';
  }

  // ---------------------------------------------------------------------------
  // Mirroring
  // ---------------------------------------------------------------------------

  void _publish({bool force = false}) {
    final controller = _controller;
    if (controller == null) return;

    final song = controller.current;
    if (song != null) {
      _known[song.id] = song;
      if (mediaItem.value?.id != song.id) mediaItem.add(mediaItemFor(song));
    }

    final order = controller.order;
    final signature = order.map((s) => s.id).join('\u0000');
    if (signature != _queueSignature) {
      _queueSignature = signature;
      for (final s in order) {
        _known[s.id] = s;
      }
      queue.add(order.map(mediaItemFor).toList());
    }
    final label = controller.sourceLabel ?? '';
    if (queueTitle.value != label) queueTitle.add(label);

    _publishState(controller, song, force: force);
  }

  void _publishState(
    PlayerController controller,
    Song? song, {
    required bool force,
  }) {
    if (song == null) {
      if (playbackState.value.processingState != AudioProcessingState.idle) {
        playbackState.add(
          playbackState.value.copyWith(
            processingState: AudioProcessingState.idle,
            playing: false,
            updatePosition: Duration.zero,
          ),
        );
        _stateSignature = '';
      }
      return;
    }

    final playing = controller.isPlaying;
    final processing = controller.isLoading
        ? AudioProcessingState.loading
        : AudioProcessingState.ready;
    final signature =
        '${song.id}|$playing|${processing.name}|'
        '${controller.repeatMode.name}|${controller.shuffleEnabled}|'
        '${controller.playbackSpeed}';
    final now = DateTime.now();
    if (!force &&
        signature == _stateSignature &&
        now.difference(_lastStateAt) < _stateInterval) {
      return;
    }
    _stateSignature = signature;
    _lastStateAt = now;

    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {MediaAction.seek},
        androidCompactActionIndices: const [0, 1, 2],
        processingState: processing,
        playing: playing,
        updatePosition: controller.position,
        bufferedPosition: controller.position,
        speed: controller.playbackSpeed,
        queueIndex: controller.currentIndex < 0
            ? null
            : controller.currentIndex,
        repeatMode: switch (controller.repeatMode) {
          RepeatMode.off => AudioServiceRepeatMode.none,
          RepeatMode.all => AudioServiceRepeatMode.all,
          RepeatMode.one => AudioServiceRepeatMode.one,
        },
        shuffleMode: controller.shuffleEnabled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Transport — every command is routed into the controller
  // ---------------------------------------------------------------------------

  @override
  Future<void> play() async {
    final controller = _controller;
    if (controller == null || controller.current == null) return;
    // The controller has a single toggle rather than play/pause, so guard on
    // the current state instead of toggling blindly.
    if (!controller.isPlaying) await controller.toggle();
  }

  @override
  Future<void> pause() async {
    final controller = _controller;
    if (controller == null) return;
    if (controller.isPlaying) await controller.toggle();
  }

  @override
  Future<void> skipToNext() async => _controller?.next();

  @override
  Future<void> skipToPrevious() async => _controller?.previous();

  @override
  Future<void> seek(Duration position) async => _controller?.seek(position);

  @override
  Future<void> setSpeed(double speed) async => _controller?.setSpeed(speed);

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    _controller?.setRepeat(switch (repeatMode) {
      AudioServiceRepeatMode.one => RepeatMode.one,
      AudioServiceRepeatMode.all => RepeatMode.all,
      _ => RepeatMode.off,
    });
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    await _controller?.setShuffle(shuffleMode != AudioServiceShuffleMode.none);
  }

  @override
  Future<void> stop() async {
    final controller = _controller;
    if (controller != null && controller.isPlaying) await controller.toggle();
    await super.stop();
  }

  // ---------------------------------------------------------------------------
  // Browse tree — read by Android Auto / MediaBrowser clients
  // ---------------------------------------------------------------------------

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    final library = _library;
    if (library == null) return const [];

    // Android asks for one of two roots: the browsable tree, or the last
    // played queue when the client requested "recent".
    if (parentMediaId == AudioService.recentRootId) {
      return _songs(library.recents);
    }

    switch (parentMediaId) {
      case AudioService.browsableRootId:
        return _folders(library);
      case _recentsId:
        return _songs(library.recents);
      case _favouritesId:
        return _songs(library.favourites);
      case _downloadsId:
        return _songs(library.downloads);
      case _albumsId:
        return [
          for (final album in library.albums)
            _folder(album, '$_albumPrefix${album.id}', album.title),
        ];
      case _playlistsId:
        return [
          for (final list in library.playlists)
            _folder(list, '$_playlistPrefix${list.id}', list.title),
        ];
    }

    if (parentMediaId.startsWith(_albumPrefix)) {
      final id = parentMediaId.substring(_albumPrefix.length);
      return _songs(await _songsOf(id, library.albums, library));
    }
    if (parentMediaId.startsWith(_playlistPrefix)) {
      final id = parentMediaId.substring(_playlistPrefix.length);
      return _songs(await _songsOf(id, library.playlists, library));
    }

    // A bare song id: some clients ask for a leaf as a one-item list.
    final song = _known[parentMediaId];
    return song == null ? const [] : [mediaItemFor(song)];
  }

  List<MediaItem> _folders(AriaMediaLibrary library) {
    final folders = <MediaItem>[
      _browse(_recentsId, 'Recently Played', '${library.recents.length} songs'),
      _browse(
        _favouritesId,
        'Favourites',
        '${library.favourites.length} songs',
      ),
    ];
    if (library.downloads.isNotEmpty) {
      folders.add(
        _browse(_downloadsId, 'Downloads', '${library.downloads.length} songs'),
      );
    }
    if (library.albums.isNotEmpty) {
      folders.add(
        _browse(_albumsId, 'Albums', '${library.albums.length} albums'),
      );
    }
    if (library.playlists.isNotEmpty) {
      folders.add(
        _browse(
          _playlistsId,
          'Playlists',
          '${library.playlists.length} playlists',
        ),
      );
    }
    return folders;
  }

  Future<List<Song>> _songsOf(
    String id,
    List<Collection> source,
    AriaMediaLibrary library,
  ) async {
    final match = source.where((c) => c.id == id);
    if (match.isEmpty) return const [];
    final collection = match.first;
    if (collection.songs.isNotEmpty) return collection.songs;
    return library.songsOf(collection);
  }

  List<MediaItem> _songs(List<Song> songs) {
    for (final song in songs) {
      _known[song.id] = song;
    }
    return songs.map(mediaItemFor).toList();
  }

  MediaItem _folder(Collection collection, String id, String title) =>
      MediaItem(
        id: id,
        title: title,
        album: collection.subtitle.isEmpty ? null : collection.subtitle,
        playable: false,
        artUri: Uri.tryParse(collection.imageUrl),
      );

  MediaItem _browse(String id, String title, String subtitle) => MediaItem(
    id: id,
    title: title,
    displaySubtitle: subtitle,
    playable: false,
  );

  @override
  Future<MediaItem?> getMediaItem(String mediaId) async {
    final song = _known[mediaId];
    if (song != null) return mediaItemFor(song);

    final controller = _controller;
    if (controller != null) {
      for (final song in controller.order) {
        if (song.id == mediaId) return mediaItemFor(song);
      }
    }

    final library = _library;
    if (library == null) return null;
    for (final song in [
      ...library.favourites,
      ...library.recents,
      ...library.downloads,
    ]) {
      if (song.id == mediaId) {
        _known[song.id] = song;
        return mediaItemFor(song);
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Starting playback from outside the app
  // ---------------------------------------------------------------------------

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    final controller = _controller;
    if (controller == null) return;
    final song = _known[mediaId] ?? await _findSong(mediaId);
    if (song == null) return;

    // Some clients replay a notification item on resume. Passing the live
    // order lets playSong jump to that row instead of collapsing a radio mix
    // into a single song. Unknown ids still start a fresh one-item queue.
    final live = controller.order;
    final queue =
        live.any((s) => s.id == song.id) ? live : null;
    await controller.playSong(song, queue: queue);
  }

  @override
  Future<void> playMediaItem(MediaItem mediaItem) =>
      playFromMediaId(mediaItem.id);

  @override
  Future<void> playFromSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    final controller = _controller;
    final library = _library;
    if (controller == null || library == null) return;
    final songs = await library.search(query);
    if (songs.isEmpty) return;
    for (final song in songs) {
      _known[song.id] = song;
    }
    await controller.playSong(songs.first, queue: songs, label: query);
  }

  @override
  Future<List<MediaItem>> search(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    final library = _library;
    if (library == null) return const [];
    final songs = await library.search(query);
    return _songs(songs);
  }

  Future<Song?> _findSong(String id) async {
    final item = await getMediaItem(id);
    return item == null ? null : _known[id];
  }
}
