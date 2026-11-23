import '../models/collection.dart';
import '../models/song.dart';

/// What the listener actually plays and saves, boiled down to artist seeds.
///
/// Derived from [LibraryStore] on demand rather than persisted separately, so
/// the profile can never drift out of sync with the library it describes.
class TasteProfile {
  const TasteProfile({
    this.artists = const [],
    this.genreQueries = const [],
    this.artistArt = const {},
  });

  /// Ranked artist names, strongest signal first.
  final List<String> artists;

  /// Extra queries that widen the mix without naming an artist.
  final List<String> genreQueries;

  /// Cover for each seeded artist, keyed by the lower-cased name.
  ///
  /// It comes from the track that earned the artist its place, so a mix card
  /// has real artwork without spending a request on it, and the cover follows
  /// whatever the listener has been playing lately.
  final Map<String, String> artistArt;

  String artFor(String artist) => artistArt[artist.toLowerCase()] ?? '';

  bool get isEmpty => artists.isEmpty && genreQueries.isEmpty;

  /// Stable key so callers can tell whether the profile changed.
  String get signature => [...artists, ...genreQueries].join('|');

  /// One artist radio per seed, in ranked order.
  ///
  /// These are plain station cards: the station is built on tap, so the card
  /// costs no request of its own and every tap draws a different queue. The
  /// cover is the artwork of the track that earned the artist its place, which
  /// keeps the row following whatever the listener has been playing lately.
  List<Collection> get mixes => [
    for (final artist in artists)
      Collection(
        id: 'station:artist:${artist.toLowerCase()}',
        title: artist,
        subtitle: 'Artist Radio',
        imageUrl: artFor(artist),
        kind: CollectionKind.station,
        query: artist,
      ),
  ];

  /// Favourites count double: saving a track is a deliberate statement, while
  /// a play may just be something that came on.
  static const _favouriteWeight = 3;
  static const _recentWeight = 2;

  /// Enough seeds to keep a whole row personal, few enough that a single
  /// afternoon cannot fan the profile out into noise.
  static const _seedLimit = 5;

  factory TasteProfile.from({
    Iterable<Song> favourites = const [],
    Iterable<Song> recents = const [],
  }) {
    final scores = <String, int>{};
    final display = <String, String>{};
    final art = <String, String>{};

    void add(Song song, int weight) {
      final name = primaryArtist(song.artist);
      if (name.isEmpty) return;
      final key = name.toLowerCase();
      scores[key] = (scores[key] ?? 0) + weight;
      display.putIfAbsent(key, () => name);
      // Favourites are visited first, so a saved track's cover wins over
      // whatever a later play happened to carry.
      if (song.imageUrl.isNotEmpty) art.putIfAbsent(key, () => song.imageUrl);
    }

    for (final song in favourites) {
      add(song, _favouriteWeight);
    }
    for (final song in recents) {
      add(song, _recentWeight);
    }

    if (scores.isEmpty) return const TasteProfile();

    final ranked = scores.keys.toList()
      ..sort((a, b) {
        final diff = scores[b]!.compareTo(scores[a]!);
        return diff != 0 ? diff : a.compareTo(b);
      });
    final seeds = ranked.take(_seedLimit).toList();

    return TasteProfile(
      artists: [for (final key in seeds) display[key]!],
      artistArt: {
        for (final key in seeds)
          if (art[key] != null) key: art[key]!,
      },
    );
  }

  /// Chart and search rows credit several performers; the first one is the
  /// artist the listener actually recognises.
  static String primaryArtist(String credit) {
    final name = credit
        .split(RegExp(r'\s*(?:,|&|feat\.?|ft\.?|x)\s*', caseSensitive: false))
        .first
        .trim();
    // Collaborations sometimes leave a trailing separator behind.
    return name.replaceAll(RegExp(r'[,&\-\s]+$'), '').trim();
  }
}
