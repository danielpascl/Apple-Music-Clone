import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/song.dart';
import 'song_matcher.dart';
import 'yt_music_api.dart';

/// Raised for anything the listener can act on: a bad link, a private
/// playlist, a response Spotify did not render.
class SpotifyImportException implements Exception {
  SpotifyImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

class SpotifyTrack {
  const SpotifyTrack({
    required this.title,
    required this.artist,
    required this.duration,
  });

  final String title;
  final String artist;
  final Duration duration;
}

class SpotifyPlaylist {
  const SpotifyPlaylist({
    required this.id,
    required this.name,
    required this.owner,
    required this.coverUrl,
    required this.tracks,
  });

  final String id;
  final String name;
  final String owner;
  final String coverUrl;
  final List<SpotifyTrack> tracks;
}

class SpotifyImportResult {
  const SpotifyImportResult({
    required this.playlist,
    required this.songs,
    required this.missing,
  });

  final SpotifyPlaylist playlist;
  final List<Song> songs;
  final List<SpotifyTrack> missing;

  int get total => playlist.tracks.length;
  int get matched => songs.length;
}

/// Reads a public Spotify playlist through its embed page.
///
/// Spotify serves that page server-rendered with a `__NEXT_DATA__` blob, so no
/// API key, login or token is involved. Only metadata comes back — never audio
/// — which is why every track still has to be re-resolved on YouTube Music.
class SpotifyImportService {
  SpotifyImportService({http.Client? client})
    : _client = client ?? http.Client();

  final http.Client _client;

  static const _agent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static final _uriPattern = RegExp(r'spotify:playlist:([A-Za-z0-9]{22})');
  static final _urlPattern = RegExp(
    r'spotify\.com/(?:intl-[a-z-]+/)?(?:embed/)?playlist/([A-Za-z0-9]{22})',
    caseSensitive: false,
  );
  static final _barePattern = RegExp(r'^[A-Za-z0-9]{22}$');
  static final _nextData = RegExp(
    r'<script[^>]*id="__NEXT_DATA__"[^>]*>(.*?)</script>',
    dotAll: true,
  );

  /// Accepts a share link, a `spotify:` URI or a bare id. Returns null when the
  /// text holds no playlist reference at all.
  static String? parseId(String input) {
    final text = input.trim();
    if (text.isEmpty) return null;
    for (final pattern in [_uriPattern, _urlPattern]) {
      final match = pattern.firstMatch(text);
      if (match != null) return match.group(1);
    }
    return _barePattern.hasMatch(text) ? text : null;
  }

  Future<SpotifyPlaylist> fetch(String playlistId) async {
    final http.Response res;
    try {
      res = await _client
          .get(
            Uri.parse('https://open.spotify.com/embed/playlist/$playlistId'),
            headers: const {'User-Agent': _agent, 'Accept': 'text/html'},
          )
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      throw SpotifyImportException(
        'Couldn\'t reach Spotify. Check your connection and try again.',
      );
    }

    if (res.statusCode == 404) {
      throw SpotifyImportException(
        'Spotify can\'t find that playlist. It may be private or deleted.',
      );
    }
    if (res.statusCode != 200) {
      throw SpotifyImportException(
        'Spotify returned an error (HTTP ${res.statusCode}). Try again later.',
      );
    }

    final html = utf8.decode(res.bodyBytes, allowMalformed: true);
    final match = _nextData.firstMatch(html);
    if (match == null) {
      throw SpotifyImportException('Couldn\'t read this playlist.');
    }

    final entity = _entity(match.group(1)!);
    final tracks = _tracks(entity);

    return SpotifyPlaylist(
      id: entity['id'] as String? ?? playlistId,
      name: _firstText([entity['name'], entity['title']]) ?? 'Spotify Playlist',
      owner: _firstText([entity['subtitle']]) ?? '',
      coverUrl: _cover(entity),
      tracks: tracks,
    );
  }

  Map<String, dynamic> _entity(String raw) {
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      throw SpotifyImportException('Couldn\'t read this playlist.');
    }
    if (decoded is! Map) {
      throw SpotifyImportException('Couldn\'t read this playlist.');
    }
    final props = decoded['props'];
    final pageProps = props is Map ? props['pageProps'] : null;
    if (pageProps is! Map) {
      throw SpotifyImportException('Couldn\'t read this playlist.');
    }
    if (pageProps['status'] == 404) {
      throw SpotifyImportException(
        'Spotify can\'t find that playlist. It may be private or deleted.',
      );
    }
    final state = pageProps['state'];
    final data = state is Map ? state['data'] : null;
    final entity = data is Map ? data['entity'] : null;
    if (entity is! Map) {
      throw SpotifyImportException(
        'Couldn\'t read this playlist. Make sure it\'s public and try again.',
      );
    }
    return Map<String, dynamic>.from(entity);
  }

  List<SpotifyTrack> _tracks(Map<String, dynamic> entity) {
    final raw = entity['trackList'];
    if (raw is! List) return const [];
    final tracks = <SpotifyTrack>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final title = _firstText([item['title']]);
      if (title == null) continue;
      tracks.add(
        SpotifyTrack(
          title: title,
          artist: _firstText([item['subtitle']]) ?? '',
          duration: Duration(
            milliseconds: (item['duration'] as num?)?.toInt() ?? 0,
          ),
        ),
      );
    }
    return tracks;
  }

  static String _cover(Map<String, dynamic> entity) {
    final sources = entity['coverArt'];
    if (sources is Map) {
      final list = sources['sources'];
      if (list is List) {
        for (final source in list) {
          final url = source is Map ? source['url'] : null;
          if (url is String && url.isNotEmpty) return url;
        }
      }
    }
    // Albums and artists only carry a visualIdentity, with no coverArt.
    final visual = entity['visualIdentity'];
    if (visual is Map) {
      final images = visual['image'];
      if (images is List) {
        String best = '';
        var bestWidth = -1;
        for (final image in images) {
          if (image is! Map) continue;
          final url = image['url'];
          if (url is! String || url.isEmpty) continue;
          final width = (image['maxWidth'] as num?)?.toInt() ?? 0;
          if (width > bestWidth) {
            bestWidth = width;
            best = url;
          }
        }
        if (best.isNotEmpty) return best;
      }
    }
    return '';
  }

  static String? _firstText(List<Object?> candidates) {
    for (final value in candidates) {
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }
}

/// Re-resolves each Spotify track on YouTube Music.
///
/// Spotify hands back no audio, so the imported playlist is really a list of
/// searches. Every hit goes through [YtMusicApi.searchSongs], which already
/// drops user uploads and podcast episodes, so the result stays audio-only.
class SpotifyImporter {
  SpotifyImporter({required this.api, this.concurrency = 4})
    : _matcher = SongMatcher(api: api);

  final YtMusicApi api;
  final int concurrency;
  final SongMatcher _matcher;

  Future<SpotifyImportResult> run(
    SpotifyPlaylist playlist, {
    void Function(int done, int total)? onProgress,
  }) async {
    final total = playlist.tracks.length;
    final songs = <Song>[];
    final missing = <SpotifyTrack>[];
    var done = 0;
    onProgress?.call(done, total);

    for (var start = 0; start < total; start += concurrency) {
      final end = start + concurrency > total ? total : start + concurrency;
      final batch = playlist.tracks.sublist(start, end);
      final found = await Future.wait(batch.map(_match));
      for (var i = 0; i < batch.length; i++) {
        final song = found[i];
        if (song == null) {
          missing.add(batch[i]);
        } else if (!songs.any((s) => s.id == song.id)) {
          songs.add(song);
        }
      }
      done = end;
      onProgress?.call(done, total);
    }

    return SpotifyImportResult(
      playlist: playlist,
      songs: songs,
      missing: missing,
    );
  }

  Future<Song?> _match(SpotifyTrack track) => _matcher.match(
    title: track.title,
    artist: track.artist,
    duration: track.duration,
  );
}
