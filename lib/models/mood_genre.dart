import 'collection.dart';
import 'song.dart';

/// One tile in YouTube Music's "Moods & genres" hub.
///
/// [color] is the tile's ARGB stripe colour as published by InnerTube
/// (`0xAARRGGBB`), so the grid matches the catalogue instead of a hand-picked
/// palette. It is stored as a plain int to keep this model free of Flutter
/// imports.
class MoodGenre {
  const MoodGenre({
    required this.name,
    required this.params,
    this.group = '',
    this.color = 0,
  });

  final String name;

  /// Browse params for `FEmusic_moods_and_genres_category`.
  final String params;

  /// The hub group this tile belongs to ("Moods & moments" or "Genres").
  final String group;

  final int color;

  bool get hasColor => (color >> 24) & 0xFF != 0;

  @override
  bool operator ==(Object other) =>
      other is MoodGenre && other.params == params;

  @override
  int get hashCode => params.hashCode;
}

/// A titled row of collections inside a mood or genre page.
class BrowseShelf {
  const BrowseShelf({required this.title, this.items = const []});

  final String title;
  final List<Collection> items;

  bool get isEmpty => items.isEmpty;
}

/// What one mood or genre page holds.
///
/// Genre pages lead with a playable "Songs" shelf, mood pages do not — they are
/// made of playlist shelves only — so callers pick whichever half is non-empty.
class MoodGenrePage {
  const MoodGenrePage({this.songs = const [], this.shelves = const []});

  final List<Song> songs;
  final List<BrowseShelf> shelves;

  bool get isEmpty => songs.isEmpty && shelves.isEmpty;
}
