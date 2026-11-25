import '../models/song.dart';

/// The orders a track list can be presented in.
///
/// [added] is the order the songs were saved in. It is the only order a
/// user-made album can genuinely be rearranged in, so it doubles as "Custom"
/// and its label changes once the list has been hand-sorted.
enum TrackOrder { added, title, artist, album, duration, year }

extension TrackOrderLabel on TrackOrder {
  String get label => switch (this) {
    TrackOrder.added => 'Custom',
    TrackOrder.title => 'Title',
    TrackOrder.artist => 'Artist',
    TrackOrder.album => 'Album',
    TrackOrder.duration => 'Duration',
    TrackOrder.year => 'Year',
  };
}

/// One sort choice: a field plus a direction.
class TrackSort {
  const TrackSort({this.order = TrackOrder.added, this.ascending = true});

  /// The saved order, untouched.
  static const custom = TrackSort();

  final TrackOrder order;
  final bool ascending;

  bool get isCustom => order == TrackOrder.added;

  /// "Title · Ascending". Only the real orders spell the direction out:
  /// "Custom · Ascending" would read like a feature that does not exist.
  String get label =>
      isCustom ? order.label : '${order.label} · $directionLabel';

  String get directionLabel => ascending ? 'Ascending' : 'Descending';

  TrackSort select(TrackOrder next) =>
      TrackSort(order: next, ascending: ascending);

  TrackSort flip() => TrackSort(order: order, ascending: !ascending);

  @override
  bool operator ==(Object other) =>
      other is TrackSort &&
      other.order == order &&
      other.ascending == ascending;

  @override
  int get hashCode => Object.hash(order, ascending);
}

/// Returns [songs] in the order [sort] asks for, without touching the input.
///
/// Ties keep the saved order: `List.sort` is not stable, so the original index
/// is used as the final tie-breaker. A list of album tracks by one artist would
/// otherwise shuffle every time the sheet is opened.
List<Song> sortSongs(List<Song> songs, TrackSort sort) {
  if (songs.length < 2) return List.of(songs);
  if (sort.isCustom) {
    return sort.ascending ? List.of(songs) : List.of(songs.reversed);
  }

  final indexed = [for (var i = 0; i < songs.length; i++) (i, songs[i])];
  indexed.sort((a, b) {
    var result = _compareField(sort.order, a.$2, b.$2);
    // Only the field is reversed: ties must keep the saved order in both
    // directions, otherwise a descending sort silently reshuffles them.
    if (!sort.ascending) result = -result;
    if (result != 0) return result;
    return a.$1.compareTo(b.$1);
  });
  return [for (final entry in indexed) entry.$2];
}

/// Keeps only the songs whose title, artist or album contains [query].
///
/// An empty or blank query is a no-op, so callers can pass a live text field
/// value straight through.
List<Song> filterSongs(List<Song> songs, String query) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return List.of(songs);
  return [
    for (final song in songs)
      if (song.title.toLowerCase().contains(needle) ||
          song.artist.toLowerCase().contains(needle) ||
          song.album.toLowerCase().contains(needle))
        song,
  ];
}

/// What a track list should show: filtered, then sorted.
List<Song> viewOf(
  List<Song> songs, {
  TrackSort sort = TrackSort.custom,
  String query = '',
}) => sortSongs(filterSongs(songs, query), sort);

int _compareField(TrackOrder order, Song a, Song b) => switch (order) {
  TrackOrder.added => 0,
  TrackOrder.title => _compareText(a.title, b.title),
  TrackOrder.artist => _compareText(a.artist, b.artist),
  TrackOrder.album => _compareText(a.album, b.album),
  TrackOrder.duration => a.duration.compareTo(b.duration),
  TrackOrder.year => _yearOf(a).compareTo(_yearOf(b)),
};

/// Case-insensitive, and a trailing number sorts numerically so "Track 2"
/// precedes "Track 10" the way a listener expects.
int _compareText(String a, String b) {
  final left = _split(a);
  final right = _split(b);
  final result = left.$1.compareTo(right.$1);
  if (result != 0) return result;
  return left.$2.compareTo(right.$2);
}

final _trailingDigits = RegExp(r'(\d+)\s*$');

/// "(track , 2)" for "Track 2", so the digits can be compared as integers.
(String, int) _split(String value) {
  final text = value.trim().toLowerCase();
  final match = _trailingDigits.firstMatch(text);
  if (match == null) return (text, 0);
  return (text.substring(0, match.start), int.tryParse(match.group(1)!) ?? 0);
}

int _yearOf(Song song) => int.tryParse(song.year.trim()) ?? 0;
