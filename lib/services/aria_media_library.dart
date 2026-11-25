import '../models/collection.dart';
import '../models/song.dart';
import 'aria_audio_handler.dart';
import 'download_store.dart';
import 'library_store.dart';
import 'yt_music_api.dart';

/// Wires the app's stores into the media session's browse tree.
///
/// Kept apart from [AriaAudioHandler] so the handler stays testable against a
/// fake library and has no opinion about where the songs come from.
class AriaStoreLibrary implements AriaMediaLibrary {
  AriaStoreLibrary({
    required LibraryStore library,
    required DownloadStore downloads,
    required YtMusicApi api,
  }) : _library = library,
       _downloads = downloads,
       _api = api;

  final LibraryStore _library;
  final DownloadStore _downloads;
  final YtMusicApi _api;

  @override
  List<Song> get favourites => _library.favourites;

  @override
  List<Song> get recents => _library.recents;

  @override
  List<Collection> get albums => _library.albums;

  /// Imported playlists are the only multi-track collections the user owns, so
  /// they are what a "Playlists" node can honestly list.
  @override
  List<Collection> get playlists => _library.imports;

  @override
  List<Song> get downloads => [
    for (final entry in _downloads.downloads)
      if (entry.isDone) entry.song,
  ];

  /// A saved collection is a header until its tracks have been fetched, which
  /// is what makes the browse tree open without a network round-trip per album.
  @override
  Future<List<Song>> songsOf(Collection collection) async {
    if (collection.songs.isNotEmpty) return collection.songs;
    final resolved = await _api.getCollection(collection);
    return resolved?.songs ?? const [];
  }

  @override
  Future<List<Song>> search(String query) => _api.searchSongs(query);
}
