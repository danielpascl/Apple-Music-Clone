import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/lyrics.dart';
import '../models/song.dart';
import 'lrc.dart';
import 'yt_music_api.dart';

/// Client for [LRCLIB](https://lrclib.net), a free community lyrics database
/// that returns real LRC timing data under CC0.
///
/// YouTube Music only ever gives us prose, so this is the only source that can
/// power a karaoke view. It is unauthenticated and needs no key, which keeps
/// the app standalone.
class LrcLib {
  LrcLib({http.Client? client, Uri? base})
    : _client = client ?? http.Client(),
      _base = base ?? Uri.parse('https://lrclib.net');

  final http.Client _client;
  final Uri _base;

  static const _timeout = Duration(seconds: 8);

  /// Looks up the exact recording first, then widens to a search.
  ///
  /// Returns `null` when nothing matched — including when the network is down,
  /// because a missing lyric sheet is not an error the listener can act on.
  Future<Lyrics?> find(Song song) async {
    if (song.title.trim().isEmpty) return null;

    final exact = await _exact(song);
    if (exact != null) return exact;

    return _search(song);
  }

  /// `/api/get` is a signature match on title, artist, album and length, so it
  /// is the highest-confidence result and worth one extra request.
  Future<Lyrics?> _exact(Song song) async {
    final duration = song.duration.inSeconds;
    final body = await _get(
      _base.replace(
        path: '/api/get',
        queryParameters: {
          'track_name': song.title,
          'artist_name': song.artist,
          if (song.album.trim().isNotEmpty) 'album_name': song.album,
          if (duration > 0) 'duration': '$duration',
        },
      ),
    );
    final record = _asRecord(body);
    return record == null ? null : _toLyrics(record);
  }

  Future<Lyrics?> _search(Song song) async {
    final body = await _get(
      _base.replace(
        path: '/api/search',
        queryParameters: {'track_name': song.title, 'artist_name': song.artist},
      ),
    );
    if (body is! List) return null;

    final candidates =
        <Map<String, dynamic>>[
          for (final entry in body)
            if (_asRecord(entry) case final record?) record,
        ].where((record) {
          final lyrics = _toLyrics(record);
          return lyrics != null && lyrics.hasTiming;
        }).toList();
    if (candidates.isEmpty) return null;

    candidates.sort((a, b) => _score(song, b).compareTo(_score(song, a)));
    final best = candidates.first;
    // A weak match is worse than no lyrics: the listener would be reading
    // somebody else's song.
    if (_score(song, best) < 0.6) return null;
    return _toLyrics(best);
  }

  Future<Object?> _get(Uri url) async {
    try {
      final res = await _client
          .get(url, headers: const {'Accept': 'application/json'})
          .timeout(_timeout);
      if (res.statusCode != 200) return null;
      return jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      // Offline, rate-limited, or malformed: all the same to the caller.
      return null;
    }
  }

  static Map<String, dynamic>? _asRecord(Object? value) {
    if (value is! Map) return null;
    final record = Map<String, dynamic>.from(value);
    if (record['instrumental'] == true) return null;
    return record;
  }

  /// Prefers the richer of the two payloads LRCLIB can return.
  static Lyrics? _toLyrics(Map<String, dynamic> record) {
    final synced = record['syncedLyrics'];
    if (synced is String && synced.trim().isNotEmpty) {
      final timed = Lrc.parse(synced);
      if (timed.isNotEmpty) {
        return Lyrics(
          text: Lyrics.plainOf(timed),
          attribution: 'LRCLIB',
          timedLines: timed,
          source: LyricsSource.lrcLib,
        );
      }
    }

    final plain = record['plainLyrics'];
    if (plain is String && plain.trim().isNotEmpty) {
      return Lyrics(
        text: plain.trim(),
        attribution: 'LRCLIB',
        source: LyricsSource.lrcLib,
      );
    }
    return null;
  }

  // --- matching -------------------------------------------------------------

  static final _brackets = RegExp(r'[\(\[].*?[\)\]]');
  static final _dashSuffix = RegExp(r'\s-\s.*$');
  static final _nonWord = RegExp(r'[^a-z0-9 ]+');
  static final _spaces = RegExp(r'\s+');

  static String _normalize(String value) => value
      .toLowerCase()
      .replaceAll(_brackets, ' ')
      .replaceAll(_dashSuffix, ' ')
      .replaceAll(_nonWord, ' ')
      .replaceAll(_spaces, ' ')
      .trim();

  static String _primaryArtist(String value) => value
      .split(RegExp(r',|&| feat\.? | ft\.? | x | and ', caseSensitive: false))
      .first
      .trim();

  /// Confidence that [record] is the same recording as [song].
  ///
  /// Title agreement dominates; the artist and the length only confirm it. A
  /// cover keeps the exact title, so the artist has to agree for a full score.
  static double _score(Song song, Map<String, dynamic> record) {
    final wantTitle = _normalize(song.title);
    final gotTitle = _normalize('${record['trackName'] ?? ''}');
    if (wantTitle.isEmpty || gotTitle.isEmpty) return 0;

    var score = wantTitle == gotTitle
        ? 0.6
        : (gotTitle.contains(wantTitle) || wantTitle.contains(gotTitle))
        ? 0.45
        : 0.15;

    final wantArtist = _normalize(_primaryArtist(song.artist));
    final gotArtist = _normalize('${record['artistName'] ?? ''}');
    if (wantArtist.isNotEmpty && gotArtist.isNotEmpty) {
      if (gotArtist.contains(wantArtist) || wantArtist.contains(gotArtist)) {
        score += 0.25;
      } else {
        // Different credit on the same title is usually a cover.
        score -= 0.2;
      }
    }

    final gotDuration = (record['duration'] as num?)?.toInt() ?? 0;
    if (song.duration.inSeconds > 0 && gotDuration > 0) {
      final delta = (song.duration.inSeconds - gotDuration).abs();
      if (delta <= 3) {
        score += 0.15;
      } else if (delta <= 10) {
        score += 0.05;
      } else {
        score -= 0.15;
      }
    }
    return score.clamp(0.0, 1.0);
  }
}

/// Picks the best available words for a track.
///
/// The chain is deliberately ordered by quality: timed words beat prose, and a
/// provider that knows the exact recording beats one that only has a search
/// hit. Every step is best-effort, so being offline simply ends with `null`.
class LyricsResolver {
  LyricsResolver({required YtMusicApi api, LrcLib? lrcLib})
    : _api = api,
      _lrcLib = lrcLib ?? LrcLib();

  final YtMusicApi _api;
  final LrcLib _lrcLib;

  /// Keyed by video id, so re-opening the sheet is instant.
  final _cache = <String, ({DateTime at, Lyrics? lyrics})>{};
  final _inFlight = <String, Future<Lyrics?>>{};
  static const _ttl = Duration(hours: 6);
  static const _limit = 200;

  Future<Lyrics?> resolve(Song song, {Duration? duration}) async {
    final id = song.id;
    if (id.isEmpty) return null;

    final hit = _cache[id];
    if (hit != null && DateTime.now().difference(hit.at) < _ttl) {
      return hit.lyrics;
    }
    final running = _inFlight[id];
    if (running != null) return running;

    final request = _resolve(song, duration);
    _inFlight[id] = request;
    try {
      final lyrics = await request;
      _store(id, lyrics);
      return lyrics;
    } finally {
      _inFlight.remove(id);
    }
  }

  Future<Lyrics?> _resolve(Song song, Duration? duration) async {
    // 1. Timed words. `duration` came from the player when available, which is
    //    more accurate than the catalogue's rounded length.
    final tuned = duration == null || duration <= Duration.zero
        ? song
        : Song(
            id: song.id,
            title: song.title,
            artist: song.artist,
            album: song.album,
            imageUrl: song.imageUrl,
            duration: duration,
            albumId: song.albumId,
            artistId: song.artistId,
            year: song.year,
            isExplicit: song.isExplicit,
          );
    final synced = await _lrcLib.find(tuned);
    if (synced != null && synced.hasTiming) return synced;

    // 2. YouTube Music's own sheet, which is what the app shipped with.
    final official = await _safeGetLyrics(song.id);
    if (official != null) return official;

    // 3. Prose from LRCLIB, better than an empty screen.
    return synced;
  }

  Future<Lyrics?> _safeGetLyrics(String videoId) async {
    try {
      return await _api.getLyrics(videoId);
    } catch (_) {
      return null;
    }
  }

  void _store(String id, Lyrics? lyrics) {
    if (_cache.length >= _limit) {
      _cache.removeWhere((_, e) => DateTime.now().difference(e.at) > _ttl);
      if (_cache.length >= _limit) _cache.clear();
    }
    _cache[id] = (at: DateTime.now(), lyrics: lyrics);
  }

  /// Drops everything; used by tests and when the market changes.
  void clear() {
    _cache.clear();
    _inFlight.clear();
  }
}
