import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/collection.dart';
import '../models/song.dart';

/// A 64-bit FNV-1a hash, used to give imported files short, stable ids.
///
/// `String.hashCode` is not stable across runs (and not across platforms), so it
/// cannot be used for anything that has to survive a restart.
int fnv1a(String value) {
  // Written with BigInt because the 64-bit constants cannot be expressed as
  // integer literals when targeting JavaScript.
  final prime = BigInt.parse('100000001b3', radix: 16);
  final mask = BigInt.parse('ffffffffffffffff', radix: 16);
  final signBit = BigInt.parse('8000000000000000', radix: 16);
  final modulus = BigInt.parse('10000000000000000', radix: 16);

  var hash = BigInt.parse('cbf29ce484222325', radix: 16);
  for (final unit in utf8.encode(value)) {
    hash = ((hash ^ BigInt.from(unit)) * prime) & mask;
  }
  // BigInt.toInt clamps instead of wrapping, so fold two's-complement by hand.
  final signed = hash >= signBit ? hash - modulus : hash;
  return signed.toInt();
}

/// One audio file the user brought in from device storage.
class LocalTrack {
  const LocalTrack({
    required this.song,
    required this.path,
    required this.addedAt,
  });

  final Song song;

  /// Absolute path to the file on disk. Kept beside the [Song] rather than in
  /// `Song.streamUrl` so nothing ever mistakes it for something to fetch.
  final String path;

  final int addedAt;
}

/// The per-file results of reading a batch of audio files.
class LocalImportOutcome {
  const LocalImportOutcome({required this.tracks, required this.skipped});

  final List<LocalTrack> tracks;

  /// File names that could not be read, in the order they were picked.
  final List<String> skipped;

  int get added => tracks.length;
  int get failed => skipped.length;
}

/// Holds the audio files imported from device storage and groups them into
/// browseable collections.
///
/// Playback needs nothing more than [pathOf]: `main.dart` composes it into the
/// player's `localPath` callback, so an imported file is played straight from
/// disk with no network round-trip.
class LocalLibrary extends ChangeNotifier {
  LocalLibrary({SharedPreferences? prefs}) : _prefs = prefs;

  static const storageKey = 'aria.local.v1';

  /// Collection id of the flat "everything imported" list.
  static const filesId = 'local:files';

  static const _albumPrefix = 'local:album:';

  SharedPreferences? _prefs;
  final _tracks = <LocalTrack>[];
  bool _ready = false;

  bool get isReady => _ready;
  bool get isEmpty => _tracks.isEmpty;
  int get count => _tracks.length;
  List<LocalTrack> get tracks => List.unmodifiable(_tracks);
  List<Song> get songs => List.unmodifiable(_tracks.map((t) => t.song));

  bool contains(String songId) => _tracks.any((t) => t.song.id == songId);

  /// Absolute path for [song], or null when it is not a local file.
  String? pathOf(Song song) => pathOfId(song.id);

  String? pathOfId(String songId) {
    for (final track in _tracks) {
      if (track.song.id == songId) return track.path;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Grouping
  // ---------------------------------------------------------------------------

  static String groupKeyFor(String artist, String album) =>
      '${artist.toLowerCase()}\u0000${album.toLowerCase()}';

  static String groupKeyOf(Song song) => groupKeyFor(song.artist, song.album);

  static String albumIdFor(String artist, String album) =>
      '$_albumPrefix${fnv1a(groupKeyFor(artist, album)).toRadixString(16)}';

  static String albumIdOf(Song song) => albumIdFor(song.artist, song.album);

  /// Everything imported, as one flat list.
  Collection get files => Collection(
    id: filesId,
    title: 'Local Files',
    subtitle: 'On this device',
    imageUrl: _tracks.isEmpty ? '' : _tracks.first.song.imageUrl,
    kind: CollectionKind.album,
    songCount: _tracks.length,
    songs: songs,
  );

  /// One collection per album tag, in the order the albums were first imported.
  List<Collection> get collections {
    final groups = <String, List<Song>>{};
    for (final track in _tracks) {
      groups.putIfAbsent(groupKeyOf(track.song), () => []).add(track.song);
    }
    return [
      for (final entry in groups.entries)
        () {
          final first = entry.value.first;
          return Collection(
            id: albumIdOf(first),
            title: first.album.isEmpty ? 'Unknown Album' : first.album,
            subtitle: first.artist.isEmpty ? 'Unknown Artist' : first.artist,
            imageUrl: entry.value
                .map((s) => s.imageUrl)
                .firstWhere((i) => i.isNotEmpty, orElse: () => ''),
            kind: CollectionKind.album,
            songCount: entry.value.length,
            songs: entry.value,
            year: first.year,
          );
        }(),
    ];
  }

  Collection? collectionById(String id) {
    if (id == filesId) return _tracks.isEmpty ? null : files;
    for (final collection in collections) {
      if (collection.id == id) return collection;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Persistence
  // ---------------------------------------------------------------------------

  Future<void> load() async {
    _prefs ??= await SharedPreferences.getInstance();
    _tracks
      ..clear()
      ..addAll(_decode(_prefs?.getString(storageKey)));
    _ready = true;
    notifyListeners();
  }

  List<LocalTrack> _decode(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const [];
      final items = decoded['items'];
      if (items is! List) return const [];
      final tracks = <LocalTrack>[];
      for (final item in items.whereType<Map>()) {
        final song = item['song'];
        final path = item['path'];
        if (song is! Map || path is! String || path.isEmpty) continue;
        tracks.add(
          LocalTrack(
            song: Song.fromJson(Map<String, dynamic>.from(song)),
            path: path,
            addedAt: (item['at'] as num?)?.toInt() ?? 0,
          ),
        );
      }
      return tracks;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _save() async {
    await _prefs?.setString(
      storageKey,
      jsonEncode({
        'version': 1,
        'items': [
          for (final track in _tracks)
            {
              'song': track.song.toJson(),
              'path': track.path,
              'at': track.addedAt,
            },
        ],
      }),
    );
  }

  // ---------------------------------------------------------------------------
  // Mutations
  // ---------------------------------------------------------------------------

  /// Adds [incoming], replacing entries that share an id so re-importing a file
  /// refreshes its tags instead of duplicating the row. Returns how many rows
  /// were new.
  Future<int> addAll(Iterable<LocalTrack> incoming) async {
    var added = 0;
    for (final track in incoming) {
      final index = _tracks.indexWhere((t) => t.song.id == track.song.id);
      if (index < 0) {
        _tracks.add(track);
        added++;
      } else {
        _tracks[index] = track;
      }
    }
    if (incoming.isEmpty) return 0;
    _tracks.sort((a, b) => a.addedAt.compareTo(b.addedAt));
    notifyListeners();
    await _save();
    return added;
  }

  Future<void> removeSongs(Iterable<String> songIds) async {
    final ids = songIds.toSet();
    if (ids.isEmpty) return;
    final before = _tracks.length;
    _tracks.removeWhere((t) => ids.contains(t.song.id));
    if (_tracks.length == before) return;
    notifyListeners();
    await _save();
  }

  Future<void> removeCollection(String collectionId) async {
    if (collectionId == filesId) return clear();
    final album = collectionById(collectionId);
    if (album == null) return;
    await removeSongs(album.songs.map((s) => s.id));
  }

  Future<void> clear() async {
    if (_tracks.isEmpty) return;
    _tracks.clear();
    notifyListeners();
    await _save();
  }

  /// Applies the order of [orderedIds] to those tracks, keeping every other
  /// track where it is.
  ///
  /// Sorting and grouping are views, so dragging inside one album only reshuffles
  /// that album's slots in the underlying flat list.
  Future<bool> reorder(List<String> orderedIds) async {
    if (orderedIds.length < 2) return false;
    final slots = <int>[];
    for (var i = 0; i < _tracks.length; i++) {
      if (orderedIds.contains(_tracks[i].song.id)) slots.add(i);
    }
    if (slots.length != orderedIds.length) return false;
    final byId = {for (final t in _tracks) t.song.id: t};
    final reordered = <LocalTrack>[];
    for (final id in orderedIds) {
      final track = byId[id];
      if (track != null) reordered.add(track);
    }
    for (var i = 0; i < slots.length; i++) {
      _tracks[slots[i]] = reordered[i];
    }
    notifyListeners();
    await _save();
    return true;
  }
}
