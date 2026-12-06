import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/collection.dart';
import '../models/song.dart';

/// Persists favourites, recently played tracks and user-made albums.
class LibraryStore extends ChangeNotifier {
  LibraryStore({SharedPreferences? prefs}) : _prefs = prefs;

  static const _favKey = 'aria.favourites';
  static const _recentKey = 'aria.recents';
  static const _albumKey = 'aria.albums';
  static const _importKey = 'aria.imports';
  static const _extrasKey = 'aria.playlistExtras';
  static const _maxRecents = 40;

  SharedPreferences? _prefs;
  final _favourites = <Song>[];
  final _recents = <Song>[];
  final _albums = <Collection>[];
  final _imports = <Collection>[];
  final _extras = <String, List<Song>>{};
  bool _ready = false;

  bool get isReady => _ready;
  List<Song> get favourites => List.unmodifiable(_favourites);
  List<Song> get recents => List.unmodifiable(_recents);
  List<Collection> get albums => List.unmodifiable(_albums);

  /// Playlists pulled in from Spotify. Kept apart from [albums] because they
  /// belong to someone else and are refreshed by re-importing, not edited.
  List<Collection> get imports => List.unmodifiable(_imports);

  bool isFavourite(Song song) => _favourites.any((s) => s.id == song.id);

  Collection? albumById(String id) {
    for (final album in _albums) {
      if (album.id == id) return album;
    }
    for (final import in _imports) {
      if (import.id == id) return import;
    }
    return null;
  }

  Future<void> load() async {
    _prefs ??= await SharedPreferences.getInstance();
    _favourites
      ..clear()
      ..addAll(_read(_favKey));
    _recents
      ..clear()
      ..addAll(_read(_recentKey));
    _albums
      ..clear()
      ..addAll(_readCollections(_albumKey));
    _imports
      ..clear()
      ..addAll(_readCollections(_importKey));
    _extras
      ..clear()
      ..addAll(_readEdits());
    _ready = true;
    notifyListeners();
  }

  List<Song> _read(String key) {
    final raw = _prefs?.getString(key);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => Song.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  List<Collection> _readCollections(String key) {
    final raw = _prefs?.getString(key);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => Collection.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _write(String key, List<Song> songs) async {
    await _prefs?.setString(
      key,
      jsonEncode(songs.map((s) => s.toJson()).toList()),
    );
  }

  Future<void> _writeAlbums() async {
    await _prefs?.setString(
      _albumKey,
      jsonEncode(_albums.map((a) => a.toJson()).toList()),
    );
  }

  Future<bool> toggleFavourite(Song song) async {
    final existing = _favourites.indexWhere((s) => s.id == song.id);
    final added = existing < 0;
    if (added) {
      _favourites.insert(0, song);
    } else {
      _favourites.removeAt(existing);
    }
    notifyListeners();
    await _write(_favKey, _favourites);
    return added;
  }

  Future<void> addRecent(Song song) async {
    _recents.removeWhere((s) => s.id == song.id);
    _recents.insert(0, song);
    if (_recents.length > _maxRecents) {
      _recents.removeRange(_maxRecents, _recents.length);
    }
    notifyListeners();
    await _write(_recentKey, _recents);
  }

  Future<void> clearRecents() async {
    _recents.clear();
    notifyListeners();
    await _write(_recentKey, _recents);
  }

  // ---------------------------------------------------------------------------
  // User albums
  // ---------------------------------------------------------------------------

  /// Creates an album and returns it. The id is derived from the title, with a
  /// numeric suffix when a same-named album already exists.
  Future<Collection> createAlbum(String name, {Song? first}) async {
    final title = name.trim();
    final base = title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    var id = 'user:$base';
    var suffix = 2;
    while (albumById(id) != null) {
      id = 'user:$base-${suffix++}';
    }
    final album = Collection(
      id: id,
      title: title,
      subtitle: 'My Album',
      imageUrl: first?.imageUrl ?? '',
      kind: CollectionKind.album,
      songs: first == null ? const [] : [first],
      songCount: first == null ? 0 : 1,
    );
    _albums.insert(0, album);
    notifyListeners();
    await _writeAlbums();
    return album;
  }

  /// Adds [song] to [albumId]. Returns false when it is already there.
  Future<bool> addToAlbum(String albumId, Song song) async {
    final index = _albums.indexWhere((a) => a.id == albumId);
    if (index < 0) return false;
    final album = _albums[index];
    if (album.songs.any((s) => s.id == song.id)) return false;
    final songs = [...album.songs, song];
    _albums[index] = album.copyWith(
      songs: songs,
      songCount: songs.length,
      imageUrl: album.imageUrl.isEmpty ? song.imageUrl : album.imageUrl,
    );
    notifyListeners();
    await _writeAlbums();
    return true;
  }

  Future<void> removeFromAlbum(String albumId, Song song) async {
    final index = _albums.indexWhere((a) => a.id == albumId);
    if (index < 0) return;
    final album = _albums[index];
    final songs = album.songs.where((s) => s.id != song.id).toList();
    _albums[index] = album.copyWith(
      songs: songs,
      songCount: songs.length,
      imageUrl: songs.isEmpty ? '' : album.imageUrl,
    );
    notifyListeners();
    await _writeAlbums();
  }

  Future<void> renameAlbum(String albumId, String name) async {
    final index = _albums.indexWhere((a) => a.id == albumId);
    if (index < 0) return;
    _albums[index] = _albums[index].copyWith(title: name.trim());
    notifyListeners();
    await _writeAlbums();
  }

  /// Moves the song at [oldIndex] to [newIndex] inside [albumId].
  ///
  /// Uses the same convention as [ReorderableList]: [newIndex] is the slot the
  /// song should occupy *before* the dragged item is removed, so moving down
  /// needs a one-step correction. Returns false when nothing changed.
  Future<bool> reorderAlbumSong(
    String albumId,
    int oldIndex,
    int newIndex,
  ) async {
    final index = _albums.indexWhere((a) => a.id == albumId);
    if (index < 0) return false;
    final album = _albums[index];
    final songs = [...album.songs];
    if (oldIndex < 0 || oldIndex >= songs.length) return false;
    var target = newIndex;
    if (target > oldIndex) target -= 1;
    if (target < 0) target = 0;
    if (target >= songs.length) target = songs.length - 1;
    if (target == oldIndex) return false;
    songs.insert(target, songs.removeAt(oldIndex));
    _albums[index] = album.copyWith(songs: songs, songCount: songs.length);
    notifyListeners();
    await _writeAlbums();
    return true;
  }

  /// Moves a whole album inside the "My Albums" shelf.
  Future<bool> reorderAlbum(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _albums.length) return false;
    var target = newIndex;
    if (target > oldIndex) target -= 1;
    if (target < 0) target = 0;
    if (target >= _albums.length) target = _albums.length - 1;
    if (target == oldIndex) return false;
    _albums.insert(target, _albums.removeAt(oldIndex));
    notifyListeners();
    await _writeAlbums();
    return true;
  }

  Future<void> deleteAlbum(String albumId) async {
    _albums.removeWhere((a) => a.id == albumId);
    notifyListeners();
    await _writeAlbums();
  }

  // ---------------------------------------------------------------------------
  // Songs added to someone else's playlist
  // ---------------------------------------------------------------------------

  /// Catalogue playlists and charts are read-only at the source, so a song the
  /// user adds is kept here, keyed by the playlist id, and merged back in when
  /// the playlist is opened.
  List<Song> extraSongsFor(String collectionId) =>
      List.unmodifiable(_extras[collectionId] ?? const <Song>[]);

  bool hasExtraSong(String collectionId, Song song) =>
      (_extras[collectionId] ?? const <Song>[]).any((s) => s.id == song.id);

  /// Adds [song] to the local overlay of [collectionId]. Returns false when it
  /// is already there.
  Future<bool> addToPlaylist(String collectionId, Song song) async {
    final songs = _extras.putIfAbsent(collectionId, () => <Song>[]);
    if (songs.any((s) => s.id == song.id)) return false;
    songs.insert(0, song);
    notifyListeners();
    await _writeEdits();
    return true;
  }

  Future<void> removeFromPlaylist(String collectionId, Song song) async {
    final songs = _extras[collectionId];
    if (songs == null) return;
    songs.removeWhere((s) => s.id == song.id);
    if (songs.isEmpty) _extras.remove(collectionId);
    notifyListeners();
    await _writeEdits();
  }

  Map<String, List<Song>> _readEdits() {
    final raw = _prefs?.getString(_extrasKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, List<Song>>{};
      decoded.forEach((key, value) {
        if (key is! String || value is! List) return;
        final songs = value
            .whereType<Map>()
            .map((e) => Song.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        if (songs.isNotEmpty) out[key] = songs;
      });
      return out;
    } catch (_) {
      return {};
    }
  }

  Future<void> _writeEdits() async {
    await _prefs?.setString(
      _extrasKey,
      jsonEncode(
        _extras.map(
          (key, songs) => MapEntry(key, songs.map((s) => s.toJson()).toList()),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Imported playlists
  // ---------------------------------------------------------------------------

  Future<void> _writeImports() async {
    await _prefs?.setString(
      _importKey,
      jsonEncode(_imports.map((a) => a.toJson()).toList()),
    );
  }

  Collection? importById(String id) {
    for (final import in _imports) {
      if (import.id == id) return import;
    }
    return null;
  }

  /// Stores [collection] as an imported playlist, replacing any earlier import
  /// of the same Spotify playlist so re-importing refreshes instead of piling
  /// duplicates up. Returns the stored collection.
  Future<Collection> saveImport(Collection collection) async {
    final index = _imports.indexWhere((c) => c.id == collection.id);
    final stored = Collection(
      id: collection.id,
      title: collection.title,
      subtitle: collection.subtitle,
      imageUrl: collection.imageUrl,
      kind: CollectionKind.playlist,
      songCount: collection.songs.length,
      songs: collection.songs,
      year: collection.year,
    );
    if (index < 0) {
      _imports.insert(0, stored);
    } else {
      _imports[index] = stored;
    }
    notifyListeners();
    await _writeImports();
    return stored;
  }

  Future<void> deleteImport(String id) async {
    _imports.removeWhere((c) => c.id == id);
    notifyListeners();
    await _writeImports();
  }
}
