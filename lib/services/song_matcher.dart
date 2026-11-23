import '../models/song.dart';
import 'yt_music_api.dart';

/// Re-resolves an editorial credit (a Spotify track, a Billboard chart row)
/// onto a playable YouTube Music song.
///
/// Charts and playlists only ever hand back metadata, so every row is really a
/// search. The scoring below is deliberately conservative: karaoke labels,
/// tribute acts and instrumental knock-offs reuse the exact title and often the
/// exact duration, so a title match alone is not enough to accept a candidate.
class SongMatcher {
  SongMatcher({required this.api});

  final YtMusicApi api;

  /// Returns the best playable match, or null when nothing credible turned up.
  ///
  /// [maxQueries] caps how many search phrasings are tried, which matters for
  /// charts where a hundred rows are resolved at once.
  Future<Song?> match({
    required String title,
    required String artist,
    Duration duration = Duration.zero,
    int limit = 8,
    int maxQueries = 3,
  }) async {
    final primary = _primaryArtist(artist);
    final normalized = _normalize(title);
    final queries = <String>{
      if (normalized.isNotEmpty && primary.isNotEmpty) '$normalized $primary',
      if (normalized.isNotEmpty) normalized,
      if (normalized.isNotEmpty && primary.isNotEmpty) '$title $primary',
    }.take(maxQueries);

    final seen = <String>{};
    Song? best;
    var bestScore = 0.0;
    for (final query in queries) {
      List<Song> found;
      try {
        found = await api.searchSongs(query, limit: limit);
      } catch (_) {
        continue;
      }
      for (final song in found) {
        if (!seen.add(song.id)) continue;
        if (_isKnockOff(song)) continue;
        if (!_artistAgrees(artist, song)) continue;
        final score = _score(title, artist, duration, song);
        if (score > bestScore) {
          bestScore = score;
          best = song;
        }
      }
      // An exact title on the right artist will not be beaten by a later query.
      if (bestScore >= 1.0) break;
    }
    return bestScore >= 0.7 ? best : null;
  }

  static final _bracket = RegExp(r'[\(\[].*?[\)\]]');
  static final _dashSuffix = RegExp(r'\s-\s.*$');
  static final _nonWord = RegExp(r'[^a-z0-9 ]+');
  static final _spaces = RegExp(r'\s+');

  static const _stopWords = <String>{
    'the',
    'a',
    'an',
    'and',
    'feat',
    'ft',
    'with',
    'from',
    'remaster',
    'remastered',
    'version',
    'edit',
    'mix',
    'live',
    'official',
    'video',
    'audio',
    'lyrics',
    'lyric',
  };

  /// Karaoke labels, tribute acts and instrumental knock-offs rank in search
  /// right beside the real release, and their durations line up too, so they
  /// have to be thrown out by name.
  static const _knockOffs = <String>{
    'karaoke',
    'tribute',
    'instrumental',
    'originally performed',
    'made famous',
    'in the style of',
    'lullaby',
    '8-bit',
    '8 bit',
    'cover version',
    'cover band',
    'sing along',
  };

  static bool _isKnockOff(Song song) {
    final haystack = '${song.title} ${song.artist}'.toLowerCase();
    return _knockOffs.any(haystack.contains);
  }

  static String _normalize(String value) {
    var text = value.toLowerCase();
    text = text.replaceAll(_bracket, ' ');
    text = text.replaceAll(_dashSuffix, ' ');
    text = text.replaceAll(_nonWord, ' ');
    return text.replaceAll(_spaces, ' ').trim();
  }

  static Set<String> _tokens(String value) => _normalize(
    value,
  ).split(' ').where((t) => t.length > 2 && !_stopWords.contains(t)).toSet();

  static String _primaryArtist(String value) {
    final first = value.split(
      RegExp(r',|&| feat\.? | ft\.? | x ', caseSensitive: false),
    );
    return first.isEmpty ? value : first.first.trim();
  }

  static final _artistSplit = RegExp(
    r',|&| feat\.? | ft\.? | x | and ',
    caseSensitive: false,
  );

  /// A title on its own is not enough: cover bands, karaoke labels and
  /// re-recordings reuse the exact title, and their durations often line up
  /// too. Most of a credited artist name has to appear in the candidate, so a
  /// stray shared word like "Big" cannot carry a bootleg through.
  static bool _artistAgrees(String artist, Song song) {
    final haystack = _tokens(song.artist);
    if (haystack.isEmpty) return false;
    for (final credit in artist.split(_artistSplit)) {
      final tokens = _tokens(credit);
      if (tokens.isEmpty) continue;
      final shared = tokens.intersection(haystack).length;
      if (shared / tokens.length >= 0.6) return true;
    }
    return false;
  }

  /// Title match dominates; the artist and the duration only confirm it. A
  /// perfect title match is accepted on its own because editorial sources and
  /// YouTube credit features differently.
  static double _score(
    String title,
    String artist,
    Duration duration,
    Song song,
  ) {
    final wantTitle = _normalize(title);
    final gotTitle = _normalize(song.title);
    if (wantTitle.isEmpty || gotTitle.isEmpty) return 0;

    double titleScore;
    if (wantTitle == gotTitle) {
      titleScore = 1;
    } else if (gotTitle.contains(wantTitle) || wantTitle.contains(gotTitle)) {
      titleScore = 0.75;
    } else {
      final want = _tokens(title);
      final got = _tokens(song.title);
      if (want.isEmpty || got.isEmpty) return 0;
      final shared = want.intersection(got).length;
      titleScore = shared / want.union(got).length * 0.7;
    }

    var score = titleScore;
    final wantArtist = _tokens(_primaryArtist(artist));
    final gotArtist = _normalize(song.artist);
    if (wantArtist.isNotEmpty &&
        wantArtist.any((token) => gotArtist.contains(token))) {
      score += 0.25;
    }
    if (duration > Duration.zero && song.duration > Duration.zero) {
      final delta = (duration - song.duration).inSeconds.abs();
      if (delta <= 4) {
        score += 0.15;
      } else if (delta <= 12) {
        score += 0.05;
      }
    }
    return score;
  }
}
