import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../models/artist.dart';
import '../models/collection.dart';
import '../models/home_feed.dart';
import '../models/lyrics.dart';
import '../models/mood_genre.dart';
import '../models/podcast.dart';
import '../models/song.dart';
import 'billboard_chart.dart';
import 'regions.dart';
import 'song_matcher.dart';
import 'spotify_import.dart';
import 'taste_profile.dart';

class YtMusicException implements Exception {
  YtMusicException(this.message);
  final String message;
  @override
  String toString() => 'YtMusicException: $message';
}

/// Client over YouTube Music's public InnerTube endpoints.
///
/// Two different clients are used on purpose:
///
/// * `WEB_REMIX` serves browse/search. Its responses are stable and already
///   carry the metadata this app needs (titles, artists, artwork, charts).
/// * `VISIONOS` serves playback. It returns direct, unciphered `url` values in
///   `streamingData` that are not offset-gated, so seeking works without a
///   signature solver or any server-side helper. It requires a visitor id,
///   which [YtMusicApi] fetches once and reuses.
///
/// Everything runs on-device; the app stays standalone.
class YtMusicApi {
  YtMusicApi({http.Client? client, String country = 'US', String? language})
    : _country = country,
      _language = language ?? regionLanguage(country),
      _client = client ?? http.Client();

  String _country;
  String _language = 'en';

  /// Two-letter market used for charts and search ranking.
  String get country => _country;

  /// Two-letter UI/catalogue language. YouTube Music ranks results against it,
  /// so an Indonesian listener gets Indonesian results ranked first.
  String get language => _language;

  set language(String value) {
    final next = value.toLowerCase();
    if (_language == next) return;
    _language = next;
    _browseCache.clear();
    _homeCache = null;
    _lyricsCache.clear();
    // Tile labels are localized, so the whole moods & genres grid is stale.
    _moodsCache = null;
  }

  /// Switches market. Every response we hold was fetched for the old market,
  /// so the caches are dropped rather than served stale.
  set country(String value) {
    final next = value.toUpperCase();
    if (_country == next) return;
    _country = next;
    _browseCache.clear();
    _homeCache = null;
    _lyricsCache.clear();
    // Trending falls back to this market's chart, so it is market-specific.
    _trendingCache = null;
    _trendingInFlight = null;
    // Chart and genre covers are "whoever is number one" in a given market.
    _chartCardArt.clear();
    _genreCardArt.clear();
    _billboardSongs.clear();
    _chartInFlight.clear();
    // The grid is a per-market catalogue, so its tile list is too.
    _moodsCache = null;
  }

  final http.Client _client;

  static const _remixVersion = '1.20250101.01.00';
  static const _androidVersion = '20.10.38';
  static const _androidAgent =
      'com.google.android.youtube/$_androidVersion (Linux; U; Android 11) gzip';
  static const _browserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  /// googlevideo will not serve byte ranges past ~1 MB to an untrusted
  /// session. The ANDROID and IOS clients both hit that wall, which caps a
  /// track at roughly its first minute. The visionOS client is still handed
  /// unrestricted stream URLs — but only when the request carries a visitor
  /// id, so [_visitorData] is fetched once and reused.
  static const _visionVersion = '1.02';
  static const _visionAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 '
      '(KHTML, like Gecko) Version/26.0 Safari/605.1.15';

  String? _visitorData;
  Future<String?>? _visitorPending;

  static const _filters = {
    'songs': 'EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D',
    'albums': 'EgWKAQIYAWoKEAkQChAFEAMQBA%3D%3D',
    'artists': 'EgWKAQIgAWoKEAkQChAFEAMQBA%3D%3D',
    'playlists': 'EgWKAQIoAWoKEAkQChAFEAMQBA%3D%3D',
    'podcasts': 'EgWKAQJYAWoKEAkQChAFEAMQBA%3D%3D',
  };

  /// Seed used to pick a different radio seed on every station tap.
  final Random _random = Random();

  static const _stationSeeds = <(String, String)>[
    ('Pop Hits', 'pop hits'),
    ('Hip-Hop Central', 'hip hop hits'),
    ('Country Roads', 'country hits'),
    ('Rock Classics', 'classic rock'),
    ('Chill Acoustic', 'chill acoustic'),
    ('R&B Nights', 'r&b hits'),
  ];

  static const _browseSeeds = <String>[
    'top hits',
    'pop',
    'hip hop',
    'rock',
    'country',
    'r&b',
  ];

  /// YouTube Music's official song charts, one playlist per market.
  ///
  /// The `FEmusic_charts` page only ever exposes *video* charts, so these
  /// playlist ids are the only route to the song charts. They are stable
  /// editions published by YouTube Charts.
  static const _chartPlaylists = <String, String>{
    'GLOBAL': 'VLPL4fGSI1pDJn6puJdseH2Rt9sMvt9E2M4i',
    'US': 'VLPL4fGSI1pDJn6O1LS0XSdF3RyO0Rq_LDeI',
    'GB': 'VLPL4fGSI1pDJn6_f5P3MnzXg9l3GDfnSlXa',
    'CA': 'VLPL4fGSI1pDJn57Q7WbODbmXjyjgXi0BTyD',
    'FR': 'VLPL4fGSI1pDJn7bK3y1Hx-qpHBqfr6cesNs',
    'ZA': 'VLPL4fGSI1pDJn7xvqMZR_9OgljLcMQpuKXN',
    'NZ': 'VLPL4fGSI1pDJn6SZ8psSiS6j-QgUACJK4gC',
    'ID': 'VLPL4fGSI1pDJn5ObxTlEPlkkornHXUiKX1z',
    'PH': 'VLPL4fGSI1pDJn4TGgtEDLeFOonvba_jrsdc',
    'VN': 'VLPL4fGSI1pDJn4bRKr6tjRWaGlqRg_zY_is',
    'KR': 'VLPL4fGSI1pDJn6jXS_Tv_N9B8Z0HTRVJE0m',
    'SA': 'VLPL4fGSI1pDJn7xNK-XdqvCsqa7I8Nx3IyW',
    'IL': 'VLPL4fGSI1pDJn4ECcNLNscMAPND-Degbd5N',
    'NO': 'VLPL4fGSI1pDJn7ywehQhyuuPWo3ayrdSOHn',
    'FI': 'VLPL4fGSI1pDJn4T5TECl_90hfJsPUu1yi2y',
    'CZ': 'VLPL4fGSI1pDJn5wV1AgglmIN_8okwTkz9WT',
    'RU': 'VLPL4fGSI1pDJn5C8dBiYt0BTREyCHbZ47qc',
    'KE': 'VLPL4fGSI1pDJn7z-3xqv1Ujjobcy2pjpZAA',
    'AE': 'VLPL4fGSI1pDJn71VxNxT-PpECxHCVv8T-oX',
    'TR': 'VLPL4fGSI1pDJn5tdVDtIAZArERm_vv4uFCR',
    'UA': 'VLPL4fGSI1pDJn4E_HoW5HB-w5vFPkYfo3dB',
    'EG': 'VLPL4fGSI1pDJn510j-1L8bMgKTyeRwPrXWY',
    'PE': 'VLPL4fGSI1pDJn4k5jOJjYpq8pluME-gNAnh',
  };

  /// First track of each chart. Used as artwork so a chart card renders
  /// instantly, before its 100 songs have been fetched.
  static const _chartSeeds = <String, String>{
    'GLOBAL': 'M5OCLifZK1w',
    'US': 'o9PuAm7d0PA',
    'GB': 'pUjE9H8QlA4',
    'CA': 'whQqQf9GRhM',
    'FR': '1Weurw_e9k0',
    'ZA': 'nLsfPrLBwiE',
    'NZ': 'U0CGsw6h60k',
    'ID': 'Jn-uRyPZaJM',
    'PH': 'kVtfXd_WdkA',
    'VN': 'OL-ZFERV-2A',
    'KR': 'AJPLgrfBiBo',
    'SA': 'hTq2eO6WAPI',
    'IL': 'DPEodkHzH-s',
    'NO': 'EM2Fnp_qnE8',
    'FI': 'e3Nio0UREgk',
    'CZ': 'evJ6gX1lp2o',
    'RU': 'mbSp4gsKaU0',
    'KE': 'SP2SIrHjJUc',
    'AE': 'RsNyLc7k6QQ',
    'TR': 'Kk1_0uGNooc',
    'UA': 'Ysy0Orp-htc',
    'EG': 'zKD_Nw3dwv0',
    'PE': '6R5i6wQCOCQ',
  };

  /// Order other markets appear in the New tab's "Charts" shelf.
  static const _chartShelfOrder = <String>[
    'GLOBAL',
    'US',
    'GB',
    'KR',
    'HK',
    'PH',
    'VN',
    'FR',
    'ID',
    'PE',
  ];

  /// Genre chart pages: `(name, browse params, artwork seed)`.
  ///
  /// Each page is opened through `FEmusic_moods_and_genres_category`, whose
  /// first shelf ("Songs") is the playable genre chart.
  static const _genreCharts = <(String, String, String)>[
    ('Pop', 'ggMPOg1uX1E5RDhrSXU2WFlQ', 'Bl0Gtp5FMd4'),
    ('Hip-hop', 'ggMPOg1uX2E4aVJuU05GOVQ0', 'BLm3kDMBXDE'),
    ('R&B & soul', 'ggMPOg1uX2JxQ2hxc2J5UFhR', '20zVdUxZdwg'),
    ('Rock', 'ggMPOg1uXzJKTm5jUEZ5Uzlu', '-eGM0IJc70Y'),
    ('Dance & electronic', 'ggMPOg1uX1NPTld3SDN3WGs4', 'rJ0D1GbDq1Q'),
    ('Latin', 'ggMPOg1uX29wWTRjMHV1dWN5', 'lFQdcPTTzSg'),
    ('K-Pop', 'ggMPOg1uX0JrbjBDOFFPSzJW', 'dTVCk33AQEs'),
    ('J-Pop', 'ggMPOg1uXzAwSjVITDBZckJR', 'SJidMDWPppI'),
    ('Indie & alternative', 'ggMPOg1uX21NWWpBbU01SDgy', 'fUdfDKyrbjk'),
    ('Country & Americana', 'ggMPOg1uX1RXcFlyZEpRb1d3', 'YQLG9O988y0'),
    ('Metal', 'ggMPOg1uXzdlSXhKZ0hMV1Z4', 'LwexLwBl3Mc'),
    ('Jazz', 'ggMPOg1uX3lPcDFRaE9wM1BS', 'YSIS560SMGE'),
    ('Classical', 'ggMPOg1uX1N4VmduTmdUR3dm', 'F1ZyommhrVo'),
    ('Folk & acoustic', 'ggMPOg1uXzBTRFBmQ3N4b0R6', 'rj5wZqReXQE'),
    ('Indonesian Pop', 'ggMPOg1uX0gxY3AwaHloSU1B', 'MODbh7nKWmQ'),
    ('Indonesian rock', 'ggMPOg1uX25wZVFYNnpwYjdz', 'YKK5_OQiEa4'),
    ('Dangdut', 'ggMPOg1uX2wyOFBacVIxMGxI', 'PBfeJYnukAA'),
    ('Blues', 'ggMPOg1uX2NXUkgxdW0zUHJp', 'ZCLIwqW0Oh0'),
    ('Reggae & caribbean', 'ggMPOg1uX1JUc2lFcDFuUUth', '3WzamI8QD2s'),
    ('Soundtracks & musicals', 'ggMPOg1uX2tWZXBsRm05cHNR', 'DNKy297YIYM'),
    ('Mandopop & cantopop', 'ggMPOg1uX2hXVUQwc0JTNXlE', '6aS4LThN--Q'),
    ('Thai', 'ggMPOg1uXzVxeTRCN0xndGpS', '_kMiOLTmqZE'),
    ('Arabic', 'ggMPOg1uX3VOQWxsblVZTFNE', 'lo1PkLBtckA'),
    ('African', 'ggMPOg1uX0UzWGxlRE5jMDVk', 'Tmcj0ezT7zk'),
    ('Family', 'ggMPOg1uXzMyY3J2SGM0bVh5', 'W--EztqhBHg'),
    // Bollywood was missing from the hand-written table; it used to be
    // reachable only through search. Its cover fills in once the page opens.
    ('Bollywood & Indian', 'ggMPOg1uX2hacTRJOU5KcndD', ''),
  ];

  static const _cacheTtl = Duration(minutes: 5);

  final _browseCache = <String, ({DateTime at, Map<String, dynamic> body})>{};

  /// Resolved stream URLs. They are IP-bound and expire, so they live in
  /// memory only and are dropped well before the signed expiry.
  final _streams = <String, ({String url, DateTime expiresAt})>{};

  /// Video renditions and caption lists, resolved from the same player
  /// response as [_streams] but cached separately because most playback never
  /// asks for them.
  final _videos = <String, ({String url, DateTime expiresAt})>{};
  final _captions = <String, List<({String lang, String label, String url})>>{};
  final _hasVideo = <String, bool>{};

  /// Lyrics never change, so they outlive the browse cache. Entries are evicted
  /// on age and the map is capped so a long session cannot grow without bound.
  final _lyricsCache = <String, ({DateTime at, Lyrics? lyrics})>{};
  static const _lyricsTtl = Duration(hours: 6);
  static const _lyricsCacheLimit = 200;

  Future<HomeFeed>? _homeInFlight;
  ({DateTime at, HomeFeed feed, String taste})? _homeCache;

  /// Billboard publishes its own charts and Spotify curates "Today's Top Hits";
  /// both read better than YouTube's own chart playlists, so they are the
  /// preferred sources with the playlist kept as a fallback.
  final _billboardCharts = BillboardCharts();
  final _spotify = SpotifyImportService();
  late final SongMatcher _matcher = SongMatcher(api: this);

  /// Rows already resolved per Billboard slug, so opening a chart after Home
  /// has warmed part of it only pays for the rest.
  final _billboardSongs = <String, _ChartCache>{};
  final _chartInFlight = <String, Future<List<Song>>>{};

  ({DateTime at, List<Song> songs})? _trendingCache;
  Future<List<Song>>? _trendingInFlight;

  /// Last artwork seen for a chart or genre card. The shelves render
  /// synchronously, so the card cannot wait for its chart to open; these maps
  /// hold whatever the most recent resolution found and the seeds below are
  /// only the very first render.
  final _chartCardArt = <String, String>{};
  final _genreCardArt = <String, String>{};

  /// The moods hub changes only when YouTube adds a seasonal tile, so it is
  /// fetched once per cache window and reused by the hub and the search tile.
  ({DateTime at, List<MoodGenre> items})? _moodsCache;

  bool _artWarming = false;
  DateTime? _artWarmedAt;
  static const _artTtl = Duration(minutes: 15);

  /// How many chart rows are matched at once. Every row costs at least one
  /// search, so this is the main lever on how long a chart takes to open.
  static const _chartConcurrency = 10;

  /// Rows shown per chart. Billboard publishes 100 for most markets and 200 for
  /// the global chart; the longer one is trimmed so the card stays honest.
  static const _chartLimit = 100;

  /// Spotify's editorial flagship. It is the closest thing to a canonical
  /// "what everyone is playing right now" list.
  static const _trendingPlaylist = '37i9dQZF1DXcBWIGoYBM5M';
  static const _trendingLimit = 30;
  static const _trendingTtl = Duration(minutes: 15);

  // ---------------------------------------------------------------------------
  // Transport
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> _mix(
    String endpoint,
    Map<String, dynamic> body,
  ) async {
    final res = await _client
        .post(
          Uri.parse(
            'https://music.youtube.com/youtubei/v1/$endpoint?prettyPrint=false',
          ),
          headers: const {
            'Content-Type': 'application/json',
            'User-Agent': _browserAgent,
            'Origin': 'https://music.youtube.com',
            'X-Goog-Api-Format-Version': '2',
          },
          body: jsonEncode({
            ...body,
            'context': {
              'client': {
                'clientName': 'WEB_REMIX',
                'clientVersion': _remixVersion,
                'hl': _language,
                'gl': country,
              },
            },
          }),
        )
        .timeout(const Duration(seconds: 20));

    if (res.statusCode != 200) {
      throw YtMusicException('$endpoint failed (HTTP ${res.statusCode})');
    }
    final decoded = jsonDecode(utf8.decode(res.bodyBytes));
    if (decoded is! Map) {
      throw YtMusicException('Unexpected $endpoint response');
    }
    return Map<String, dynamic>.from(decoded);
  }

  Future<Map<String, dynamic>> _browse(String browseId) =>
      _mix('browse', {'browseId': browseId});

  Future<Map<String, dynamic>> _browseCategory(String params) => _mix(
    'browse',
    {'browseId': 'FEmusic_moods_and_genres_category', 'params': params},
  );

  Future<Map<String, dynamic>> _browseCached(String browseId) async {
    final hit = _browseCache[browseId];
    if (hit != null && DateTime.now().difference(hit.at) < _cacheTtl) {
      return hit.body;
    }
    final body = await _browse(browseId);
    _browseCache[browseId] = (at: DateTime.now(), body: body);
    return body;
  }

  Future<Map<String, dynamic>> _search(String query, String? filter) => _mix(
    'search',
    {'query': query, if (filter != null) 'params': _filters[filter]},
  );

  // ---------------------------------------------------------------------------
  // Discovery
  // ---------------------------------------------------------------------------

  /// Artists the listener plays most, supplied by the library so the Home feed
  /// can grow towards their taste instead of staying purely editorial.
  TasteProfile taste = const TasteProfile();

  Future<HomeFeed> getHomeFeed({bool refresh = false}) {
    final cached = _homeCache;
    if (!refresh &&
        cached != null &&
        cached.taste == taste.signature &&
        DateTime.now().difference(cached.at) < _cacheTtl) {
      return Future.value(cached.feed);
    }
    final pending = _homeInFlight;
    if (pending != null) return pending;

    final future = _loadHomeFeed();
    _homeInFlight = future;
    future
        .then((feed) {
          _homeCache = (at: DateTime.now(), feed: feed, taste: taste.signature);
        })
        .catchError((_) {});
    future.whenComplete(() {
      if (identical(_homeInFlight, future)) _homeInFlight = null;
    });
    return future;
  }

  /// Artists the album shelves are anchored on.
  ///
  /// Deriving the shelf from the chart alone means it is whatever novelty
  /// single is peaking that week, which is exactly how the shelves filled up
  /// with cheap regional singles. These picks have a real catalogue, and the
  /// chart artists are appended afterwards so the row still follows the market.
  static const _editorialArtists = <String, List<String>>{
    'ID': ['Tulus', 'Nadin Amizah', 'Bernadya', 'Pamungkas', 'NIKI'],
    'MY': ['Naim Daniel', 'Yuna', 'Ernie Zakri'],
    'PH': ['Zack Tabudlo', 'Moira Dela Torre', 'Arthur Nery'],
    'HK': ['Jay Chou', 'Eason Chan', 'G.E.M.', 'JJ Lin', 'Mayday'],
    'KR': ['IU', 'NewJeans', 'BTS'],
    'JP': ['YOASOBI', 'Fujii Kaze', 'Ado'],
    'TH': ['Phum Viphurit', 'Three Man Down'],
    'VN': ['Hoàng Dũng', 'Mỹ Tâm'],
    'TR': ['Sezen Aksu', 'Tarkan'],
  };

  static const _editorialArtistsDefault = <String>[
    'Taylor Swift',
    'Billie Eilish',
    'The Weeknd',
    'SZA',
    'Bad Bunny',
  ];

  static List<String> _editorialArtistsFor(String market) =>
      _editorialArtists[market] ?? _editorialArtistsDefault;

  Future<HomeFeed> _loadHomeFeed() async {
    // Trending and the album shelf are independent network calls, so they are
    // started together instead of one after the other.
    final trending = getTrending(limit: 24);
    final albums = _albumsForArtists(_editorialArtistsFor(_chartMarket));
    final forYou = _forYou();
    // The lead chart card is the first thing on Home, so its real cover is
    // worth waiting for. This runs alongside the calls above, so it costs no
    // extra wall-clock time unless it is the slowest of the four.
    final leadArt = _resolveCardArt(_chartMarket);

    final feed = HomeFeed(
      trending: await trending,
      // The lead card is the first thing on Home, so give its real cover a
      // short chance to land before the cards are built. Everything else is
      // resolved after paint.
      charts: await _withCardArt(leadArt),
      // A different slice of the genre charts every load, so the row does not
      // freeze on the same fourteen tiles.
      playlists: getMadeForYou(),
      albums: await albums,
      stations: _stations(),
      forYou: await forYou,
    );
    _warmArt();
    return feed;
  }

  /// Waits for [work], but never long enough to hold Home back.
  Future<List<Collection>> _withCardArt(Future<void> work) async {
    try {
      await work.timeout(const Duration(seconds: 3));
    } catch (_) {
      // Late artwork still lands in the map and shows up next time.
    }
    return getSongCharts();
  }

  /// Resolves one chart's number one so its card can show the right cover.
  Future<void> _resolveCardArt(String market) async {
    try {
      final songs = await _chartSongs(
        market,
        limit: 1,
      ).timeout(const Duration(seconds: 8));
      if (songs.isNotEmpty) _rememberChartArt(market, songs.first.imageUrl);
    } catch (_) {
      // The card keeps its seed artwork when the chart cannot be read.
    }
  }

  /// The "Made For You" row: one artist radio per seed in the taste profile.
  ///
  /// This used to be a shuffled slice of the genre charts, which is editorial
  /// content wearing a personal name. Stations are ordinary cards that are
  /// resolved on tap, so the row is both genuinely personal and free to build —
  /// no request is spent until the listener opens one, and every open draws a
  /// new queue from the radio endpoint.
  ///
  /// Genre charts still fill the row until the library has something to say,
  /// so a fresh install does not show an empty shelf.
  List<Collection> getMadeForYou() {
    final mixes = taste.mixes;
    if (mixes.isEmpty) return getGenreCharts(mix: true).take(14).toList();
    final row = List<Collection>.of(mixes)
      // The seed cover comes from whatever resolution the library stored, which
      // is usually a thumbnail; the card is drawn full size, so ask the CDN for
      // a bigger rendition of the same image.
      ..shuffle(_random);
    final upgraded = [
      for (final mix in row)
        mix.imageUrl.isEmpty
            ? mix
            : mix.copyWith(imageUrl: upgradeArt(mix.imageUrl)),
    ];
    // A short profile would leave a three-tile row, which reads as broken
    // rather than personal, so the genre charts round it out.
    if (upgraded.length < 8) {
      upgraded.addAll(getGenreCharts(mix: true).take(8 - upgraded.length));
    }
    return upgraded;
  }

  /// Builds the "For You" row from the listener's own artists.
  ///
  /// Returns nothing on a fresh install so Home stays purely editorial until
  /// there is something real to personalise with — that is the "starts local,
  /// then adapts" behaviour. Failures are swallowed: a missing personal row is
  /// never worth breaking Home over.
  Future<List<Collection>> _forYou() async {
    final seeds = List<String>.of(taste.artists)..shuffle(_random);
    if (seeds.isEmpty) return const [];

    // Rotating the seed artists (and the album order afterwards) is what makes
    // the row feel alive: each visit draws a different handful of releases from
    // the same taste profile instead of the identical ten covers forever.
    final picked = seeds.take(4).toList();
    final rows = await Future.wait(
      picked.map(
        (artist) => searchAlbums(
          artist,
          limit: 6,
        ).catchError((_) => const <Collection>[]),
      ),
    );
    final merged = _mergeAlbums(rows, picked).toList()..shuffle(_random);
    return merged.take(10).toList();
  }

  /// YouTube Music localises its "new releases" and "explore" pages by the
  /// caller's IP, ignoring `gl`, so those pages return content for the server's
  /// own location. The charts endpoint *does* honour `gl`, so the New tab is
  /// built from the local chart instead.
  Future<NewFeed> getNewFeed() async {
    final songs = await _chartSongs(_chartMarket, limit: 40);
    final artists = [
      ..._editorialArtistsFor(_chartMarket).take(3),
      ..._leadArtists(songs, 2),
    ];

    return NewFeed(
      albums: await _albumsForArtists(artists),
      singles: songs.take(40).toList(),
      charts: getSongCharts(),
      playlists: getGenreCharts(),
    );
  }

  Future<List<Collection>> getFeaturedPlaylists() async => getGenreCharts();

  /// Interleaves per-artist album results so one prolific artist cannot fill the
  /// row, and drops entries whose artist does not match what we searched for
  /// (YouTube search happily returns unrelated uploads for a long query).
  static List<Collection> _mergeAlbums(
    Iterable<List<Collection>> rows,
    List<String> artists,
  ) {
    final lists = rows.toList();
    final out = <Collection>[];
    final seen = <String>{};
    for (var i = 0; lists.isNotEmpty; i++) {
      var added = false;
      for (var j = 0; j < lists.length; j++) {
        if (i >= lists[j].length) continue;
        added = true;
        final album = lists[j][i];
        if (!seen.add(album.id)) continue;
        final wanted = j < artists.length ? artists[j].toLowerCase() : '';
        if (wanted.isNotEmpty &&
            !album.subtitle.toLowerCase().contains(wanted)) {
          continue;
        }
        out.add(album);
      }
      if (!added) break;
    }
    return out;
  }

  /// Chart rows usually credit several artists; taking the first few gives the
  /// album rows enough variety without extra API calls.
  static List<String> _leadArtists(List<Song> songs, int count) {
    final out = <String>[];
    for (final song in songs) {
      final name = song.artist
          .split(RegExp(r'\s*(?:,|&|feat\.?|ft\.?)\s*'))
          .first
          .trim();
      if (name.isEmpty || out.contains(name)) continue;
      out.add(name);
      if (out.length == count) break;
    }
    return out;
  }

  Future<List<Collection>> _albumsForArtists(List<String> artists) async {
    if (artists.isEmpty) return const [];
    final results = await Future.wait(
      artists.map(
        (a) =>
            searchAlbums(a, limit: 6).catchError((_) => const <Collection>[]),
      ),
    );
    return _mergeAlbums(results, artists);
  }

  // ---------------------------------------------------------------------------
  // Charts
  // ---------------------------------------------------------------------------

  /// Market whose song chart leads the Home and New tabs.
  ///
  /// Most markets publish no chart at all, so fall back to the global one
  /// rather than showing an empty tab.
  String get _chartMarket => _hasChart(country) ? country : 'GLOBAL';

  static bool _hasChart(String market) =>
      _chartPlaylists.containsKey(market) || billboardSlugs.containsKey(market);

  /// Card id for a market. Billboard-only markets get a synthetic id so nothing
  /// downstream mistakes them for a YouTube playlist id.
  static String _chartId(String market) =>
      _chartPlaylists[market] ?? 'billboard:${billboardSlugs[market]}';

  /// Reverse lookup from a card id back to its market code.
  String? _marketForId(String id) {
    if (id.startsWith('billboard:')) {
      final slug = id.substring('billboard:'.length);
      for (final entry in billboardSlugs.entries) {
        if (entry.value == slug) return entry.key;
      }
      return null;
    }
    for (final entry in _chartPlaylists.entries) {
      if (entry.value == id) return entry.key;
    }
    return null;
  }

  Collection _chartCard(String market) => Collection(
    id: _chartId(market),
    title: market == 'GLOBAL'
        ? 'Top Songs Global'
        : 'Top Songs ${regionName(market)}',
    // Billboard's regional charts are 25 songs, not 100, so the label stays
    // generic rather than promising a length it does not have.
    subtitle: billboardSlugs.containsKey(market) ? 'Billboard' : 'Chart',
    // The card shows whoever is actually on top of that chart right now. The
    // static seeds are only there for the very first paint, before any chart
    // has been resolved.
    imageUrl:
        _chartCardArt[market] ??
        _fallbackArt(_chartSeeds[market] ?? _chartSeeds['GLOBAL']!),
    kind: CollectionKind.chart,
    songCount: _chartLimit,
  );

  /// Chart cards for the carousel: this market first, then the fixed rotation.
  List<Collection> getSongCharts() {
    final lead = _chartMarket;
    final out = <Collection>[_chartCard(lead)];
    for (final market in _chartShelfOrder) {
      if (market == lead || !_hasChart(market)) continue;
      out.add(_chartCard(market));
    }
    return out;
  }

  /// One market's chart, sourced from Billboard so the listing is the real
  /// published one instead of YouTube's regionalised playlist.
  ///
  /// Billboard only ships metadata, so every row is resolved onto a playable
  /// YouTube Music song. A market with no Billboard chart, or a Billboard page
  /// that cannot be read, falls back to the YouTube chart playlist.
  Future<Collection?> getSongChart(String market) async {
    final target = _hasChart(market) ? market : 'GLOBAL';
    final card = _chartCard(target);
    final songs = await _chartSongs(target, limit: _chartLimit);
    if (songs.isEmpty) return null;
    _rememberChartArt(target, songs.first.imageUrl);

    return Collection(
      id: card.id,
      title: card.title,
      subtitle: card.subtitle,
      imageUrl: songs.first.imageUrl.isEmpty
          ? card.imageUrl
          : songs.first.imageUrl,
      kind: CollectionKind.chart,
      songs: songs,
      songCount: songs.length,
    );
  }

  /// Chart rows for a market, Billboard first with the YouTube playlist as the
  /// fallback.
  ///
  /// `limit` is how many rows the caller actually needs, and it is what gets
  /// resolved: Home only asks for 24, so it pays for 24 matches and opening the
  /// full chart later resolves the rest from where that left off.
  Future<List<Song>> _chartSongs(String market, {required int limit}) async {
    final target = _hasChart(market) ? market : 'GLOBAL';

    final slug = billboardSlugFor(target);
    if (slug != null) {
      final songs = await _chartFromBillboard(slug, limit: limit);
      if (songs.isNotEmpty) return songs;
    }

    // The global chart is Billboard-only. YouTube's own global playlist is
    // served relative to the caller's IP, so it came back as whichever region
    // the request egressed from — a "Top Songs Global" full of local artists.
    // An empty result is honest; a wrong-country roster is not.
    if (target == 'GLOBAL') return const [];

    final id = _chartPlaylists[target];
    if (id == null) return const [];
    try {
      final playlist = await getPlaylist(id);
      return (playlist?.songs ?? const <Song>[]).take(limit).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Resolved rows for one Billboard slug, cached and extended in place.
  Future<List<Song>> _chartFromBillboard(
    String slug, {
    required int limit,
  }) async {
    // A concurrent caller already resolving this slug is worth waiting for:
    // it may well cover the rows this caller needs.
    final pending = _chartInFlight[slug];
    if (pending != null) {
      try {
        await pending;
      } catch (_) {
        // Fall through and try again below.
      }
      final warmed = _billboardSongs[slug];
      if (_isFresh(warmed) && warmed!.resolved >= limit) {
        return warmed.songs.take(limit).toList();
      }
    }

    final cached = _billboardSongs[slug];
    if (_isFresh(cached) && cached!.resolved >= limit) {
      return cached.songs.take(limit).toList();
    }

    final future = _loadBillboardChart(slug, limit);
    _chartInFlight[slug] = future;
    try {
      return await future;
    } finally {
      if (identical(_chartInFlight[slug], future)) _chartInFlight.remove(slug);
    }
  }

  bool _isFresh(_ChartCache? cache) =>
      cache != null && DateTime.now().difference(cache.at) < _cacheTtl;

  void _rememberChartArt(String market, String art) {
    if (art.isEmpty) return;
    _chartCardArt[market] = art;
  }

  /// Fills the card artwork for the shelves Home has already drawn.
  ///
  /// Chart and genre cards have to render synchronously, so their real cover —
  /// whoever is number one — is only known after the page behind them has been
  /// resolved. This resolves the top row of each visible card in the background
  /// and the next Home load picks the artwork up. One row per chart keeps it
  /// cheap: the full listing is still resolved on demand when a card is opened.
  ///
  /// Genre tiles are re-resolved on a rotation rather than only once: the
  /// catalogue reshuffles constantly, so a tile that kept its first cover would
  /// advertise a song that has long left the top of that chart.
  Future<void> _warmArt() async {
    if (_artWarming) return;
    final last = _artWarmedAt;
    if (last != null && DateTime.now().difference(last) < _artTtl) return;
    _artWarming = true;
    _artWarmedAt = DateTime.now();

    try {
      final markets = getSongCharts().map((card) => card.id).toList();
      final genres = List.of(_genreCharts)..shuffle(_random);
      // Tiles that have never resolved come first, then the remaining slots
      // take a shuffled slice of the rest so every genre's cover is refreshed
      // over time instead of the first six freezing forever.
      final stale = genres
          .where((genre) => !_genreCardArt.containsKey(genre.$1))
          .toList();
      final fresh = genres
          .where((genre) => _genreCardArt.containsKey(genre.$1))
          .toList();
      final pendingGenres = <(String, String, String)>[
        ...stale,
        ...fresh,
      ].take(6).toList();

      await Future.wait([
        for (final id in markets.take(6))
          () async {
            final market = _marketForId(id);
            if (market == null) return;
            try {
              final songs = await _chartSongs(market, limit: 1);
              if (songs.isNotEmpty) {
                _rememberChartArt(market, songs.first.imageUrl);
              }
            } catch (_) {
              // A chart that cannot be resolved keeps its seed artwork.
            }
          }(),
        for (final genre in pendingGenres)
          () async {
            final card = genreCard(genre.$1);
            if (card == null) return;
            try {
              await getGenreChart(card);
            } catch (_) {
              // Same here: the seed stays until a later attempt succeeds.
            }
          }(),
      ]);
    } catch (_) {
      // Artwork is cosmetic: a failure must never surface to the caller.
    } finally {
      _artWarming = false;
    }
  }

  Future<List<Song>> _loadBillboardChart(String slug, int limit) async {
    final entries = await _billboardCharts.fetch(slug);
    if (entries.isEmpty) return const [];

    final cached = _isFresh(_billboardSongs[slug])
        ? _billboardSongs[slug]
        : null;
    final songs = cached == null ? <Song>[] : List<Song>.of(cached.songs);
    final seen = songs.map((song) => song.id).toSet();

    final wanted = entries.take(min(limit, _chartLimit)).toList();
    final start = min(cached?.resolved ?? 0, wanted.length);

    for (var index = start; index < wanted.length; index += _chartConcurrency) {
      final end = min(index + _chartConcurrency, wanted.length);
      final batch = wanted.sublist(index, end);
      final found = await Future.wait(
        batch.map(
          (entry) => _matcher
              .match(
                title: entry.title,
                artist: entry.artist,
                limit: 5,
                maxQueries: 2,
              )
              .catchError((_) => null),
        ),
      );
      for (var i = 0; i < found.length; i++) {
        final song = found[i];
        if (song == null || !seen.add(song.id)) continue;
        final entry = batch[i];
        // The chart is Billboard's, so its title and artist win: a matched
        // video can be credited to a different uploader (a localised
        // compilation, a featured-only listing), which is what made the
        // global chart read as another country's roster. The artwork is also
        // Billboard's — the official release cover beats a video thumbnail.
        final art = entry.imageUrl;
        songs.add(
          song.copyWith(
            title: entry.title,
            artist: entry.artist,
            imageUrl: art == null ? null : upgradeArt(art),
          ),
        );
      }
    }

    _billboardSongs[slug] = _ChartCache(DateTime.now(), songs, wanted.length);
    return songs.take(limit).toList();
  }

  /// One card per genre chart. Opening a card resolves the songs on demand.  ///
  /// With [mix] the row is rotated, so the fourteen tiles on Home are a
  /// different slice of the catalogue each time the feed reloads.
  List<Collection> getGenreCharts({bool mix = false}) {
    final genres = List.of(_genreCharts);
    if (mix) genres.shuffle(_random);
    return [for (final genre in genres) genreCard(genre.$1)!];
  }

  /// Looks up a genre chart by its display name, so callers outside this
  /// service never have to know the browse parameters.
  Collection? genreCard(String name) {
    final wanted = name.trim().toLowerCase();
    for (final genre in _genreCharts) {
      if (genre.$1.toLowerCase() != wanted) continue;
      return Collection(
        id: 'genre:${genre.$2}',
        title: genre.$1,
        subtitle: 'Top songs',
        // Once the genre page has been opened at least once, the tile shows
        // whoever is actually topping that chart.
        imageUrl: _genreCardArt[genre.$1] ?? _seedArt(genre.$3),
        kind: CollectionKind.chart,
        songCount: 50,
      );
    }
    return null;
  }

  /// Seed artwork for a card that has never been resolved. Genres added from
  /// the live mood grid carry no seed, so they start blank and fill in the
  /// first time the page opens.
  static String _seedArt(String seed) => seed.isEmpty ? '' : _fallbackArt(seed);

  /// Resolves a genre card into its 50-song chart.
  ///
  /// The genre pages have five shelves; only the first one holds playable
  /// tracks for this chart. Its title is localised ("Songs", "Lagu", "Temas",
  /// ...), so instead of matching a literal we take the first shelf that
  /// actually parses into songs. Later shelves hold playlists, community
  /// playlists, music videos and albums, which yield no rows or only
  /// non-track entries.
  Future<Collection?> getGenreChart(Collection card) async {
    final params = card.id.substring('genre:'.length);
    final body = await _browseCategory(params);
    for (final shelf in _shelves(body)) {
      final songs = _songsFromRows(_rows(shelf.items));
      if (songs.isEmpty) continue;
      final art = songs.first.imageUrl;
      if (art.isNotEmpty) _genreCardArt[card.title] = art;
      return Collection(
        id: card.id,
        title: card.title,
        subtitle: card.subtitle,
        imageUrl: art.isEmpty ? card.imageUrl : art,
        kind: CollectionKind.chart,
        songs: songs,
        songCount: songs.length,
      );
    }

    // Pages such as "Decades" carry no playable song shelf at all — they only
    // list decade playlists — so the newest one stands in for the chart. An
    // empty page with a retry button would be the alternative, and that reads
    // as a bug next to every other genre that works.
    for (final shelf in _shelves(body)) {
      for (final item in shelf.items) {
        final node = item['musicTwoRowItemRenderer'];
        if (node is! Map) continue;
        final id = _browseId(node, 'VL');
        if (id == null) continue;
        final playlist = await getPlaylist(id, title: card.title);
        if (playlist == null || playlist.songs.isEmpty) continue;
        if (playlist.imageUrl.isNotEmpty) {
          _genreCardArt[card.title] = playlist.imageUrl;
        }
        return Collection(
          id: card.id,
          title: card.title,
          subtitle: playlist.title,
          imageUrl: playlist.imageUrl.isEmpty
              ? card.imageUrl
              : playlist.imageUrl,
          kind: CollectionKind.chart,
          songs: playlist.songs,
          songCount: playlist.songs.length,
        );
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Moods & genres
  // ---------------------------------------------------------------------------

  /// The "Moods & genres" hub, as two groups of coloured tiles.
  ///
  /// The tiles are published by the bureau every few weeks (Hanukkah comes and
  /// goes), so the grid is read live rather than hard-coded; only the genre
  /// chart table needed a static copy, because Home has to render before any
  /// network call finishes.
  Future<List<MoodGenre>> getMoodsAndGenres() async {
    final cached = _moodsCache;
    if (cached != null && DateTime.now().difference(cached.at) < _cacheTtl) {
      return cached.items;
    }

    final body = await _browse('FEmusic_moods_and_genres');
    final out = <MoodGenre>[];
    final seen = <String>{};

    for (final node in _walk(body)) {
      final grid = node['gridRenderer'];
      if (grid is! Map) continue;

      final header = grid['header'];
      var group = '';
      if (header is Map) {
        final gridHeader = header['gridHeaderRenderer'];
        if (gridHeader is Map) group = _text(gridHeader['title']);
      }

      final items = grid['items'];
      if (items is! List) continue;

      for (final item in items.whereType<Map>()) {
        final button = item['musicNavigationButtonRenderer'];
        if (button is! Map) continue;

        final params = _browseParams(button['clickCommand']);
        if (params.isEmpty || !seen.add(params)) continue;

        final name = _text(button['buttonText']).trim();
        if (name.isEmpty) continue;

        var color = 0;
        final solid = button['solid'];
        if (solid is Map) {
          final stripe = solid['leftStripeColor'];
          if (stripe is num) color = stripe.toInt();
        }

        out.add(
          MoodGenre(name: name, params: params, group: group, color: color),
        );
      }
    }

    if (out.isNotEmpty) {
      _moodsCache = (at: DateTime.now(), items: out);
    }
    return out;
  }

  /// One mood or genre page: a playable song shelf for genres, playlist
  /// shelves for moods.
  Future<MoodGenrePage> getMoodGenrePage(MoodGenre tile) async {
    final body = await _browseCategory(tile.params);
    final shelves = <BrowseShelf>[];
    for (final shelf in _shelves(body)) {
      if (shelf.items.isEmpty) continue;
      final items = _twoRowCollections(shelf.items);
      if (items.isEmpty) continue;
      shelves.add(BrowseShelf(title: shelf.title, items: items));
    }
    return MoodGenrePage(songs: _songsFromRows(_rows(body)), shelves: shelves);
  }

  /// Podcast channels matching [query]. Podcasts have no browse landing page
  /// (`FEmusic_podcasts` is a 404), so search is the only way in.
  Future<List<Collection>> searchPodcasts(
    String query, {
    int limit = 12,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final body = await _search(trimmed, 'podcasts');

    final out = <Collection>[];
    final seen = <String>{};
    for (final row in _rows(body)) {
      final id = _browseId(row, 'UC');
      if (id == null || !seen.add(id)) continue;
      final columns = _flexColumns(row);
      if (columns.isEmpty || columns.first.isEmpty) continue;
      final parts = _metaParts(row);
      out.add(
        Collection(
          id: 'podcast:$id',
          title: columns.first,
          subtitle: parts.isEmpty ? 'Podcast' : parts.join(' · '),
          imageUrl: _thumb(row) ?? '',
          kind: CollectionKind.playlist,
        ),
      );
      if (out.length == limit) break;
    }
    return out;
  }

  /// A podcast channel: banner, avatar, subscriber count, latest episodes and
  /// whatever shows it publishes.
  Future<PodcastChannel?> getPodcastChannel(String id) async {
    final body = await _browseCached(id);

    Map? visual;
    for (final node in _walk(body)) {
      final header = node['musicVisualHeaderRenderer'];
      if (header is Map) {
        visual = header;
        break;
      }
    }

    final name = visual == null ? _header(body).title : _text(visual['title']);
    if (name.isEmpty) return null;

    final episodes = _episodes(body);
    final shows = <Collection>[];
    final playlists = <Collection>[];
    for (final shelf in _shelves(body)) {
      final items = _twoRowCollections(shelf.items);
      for (final item in items) {
        if (item.id.startsWith('podcast:')) {
          shows.add(item);
        } else {
          playlists.add(item);
        }
      }
    }

    return PodcastChannel(
      id: id,
      name: name,
      avatarUrl: visual == null
          ? ''
          : (_thumb(visual['foregroundThumbnail']) ?? ''),
      bannerUrl: visual == null ? '' : (_thumb(visual['thumbnail']) ?? ''),
      subscribers: _subscribers(body),
      episodes: episodes,
      shows: shows,
      playlists: playlists,
    );
  }

  /// A podcast series (`MPSPPL…`).
  ///
  /// Its page has no `primaryContents`; the header and the episode shelf both
  /// live under the first tab, which is why `_header` is not enough on its own
  /// for the artwork (that one needs the header node itself, not a walk).
  Future<PodcastShow?> getPodcastShow(String id) async {
    final body = await _browseCached(id);
    final header = _header(body);
    if (header.title.isEmpty) return null;

    return PodcastShow(
      id: id,
      title: header.title,
      author: header.artist,
      description: header.description,
      imageUrl: header.image,
      episodes: _episodes(body),
    );
  }

  /// "Trending now" is Spotify's Today's Top Hits, resolved onto playable
  /// YouTube Music songs. YouTube's own chart playlist is the fallback so the
  /// shelf is never empty.
  Future<List<Song>> getTrending({int limit = 24}) {
    final cached = _trendingCache;
    if (cached != null && DateTime.now().difference(cached.at) < _trendingTtl) {
      return Future.value(cached.songs.take(limit).toList());
    }
    final pending = _trendingInFlight;
    if (pending != null) {
      return pending.then((songs) => songs.take(limit).toList());
    }

    final future = _loadTrending();
    _trendingInFlight = future;
    future
        .then((songs) {
          if (songs.isNotEmpty) {
            _trendingCache = (at: DateTime.now(), songs: songs);
          }
        })
        .catchError((_) {});
    future.whenComplete(() {
      if (identical(_trendingInFlight, future)) _trendingInFlight = null;
    });
    return future.then((songs) => songs.take(limit).toList());
  }

  Future<List<Song>> _loadTrending() async {
    try {
      final playlist = await _spotify.fetch(_trendingPlaylist);
      final tracks = playlist.tracks.take(_trendingLimit).toList();
      if (tracks.isNotEmpty) {
        final importer = SpotifyImporter(
          api: this,
          concurrency: _chartConcurrency,
        );
        final result = await importer.run(
          SpotifyPlaylist(
            id: playlist.id,
            name: playlist.name,
            owner: playlist.owner,
            coverUrl: playlist.coverUrl,
            tracks: tracks,
          ),
        );
        if (result.songs.isNotEmpty) return result.songs;
      }
    } catch (_) {
      // Fall through to the YouTube chart.
    }
    return _chartSongs(_chartMarket, limit: _trendingLimit);
  }

  Future<List<Song>> getBrowseSeeds() async {
    final rows = await Future.wait(
      _browseSeeds.map(
        (s) => searchSongs(s, limit: 10).catchError((_) => const <Song>[]),
      ),
    );
    return rows.expand((r) => r).toList();
  }

  // ---------------------------------------------------------------------------
  // Search
  // ---------------------------------------------------------------------------

  Future<List<Song>> searchSongs(String query, {int limit = 30}) async {
    if (query.trim().isEmpty) return const [];
    final body = await _search(query, 'songs');
    return _songsFromRows(_rows(body)).take(limit).toList();
  }

  Future<List<Collection>> searchAlbums(String query, {int limit = 12}) async {
    if (query.trim().isEmpty) return const [];
    final body = await _search(query, 'albums');
    return _collectionsFromRows(body, CollectionKind.album, 'MPRE', limit);
  }

  Future<List<Collection>> searchPlaylists(
    String query, {
    int limit = 12,
  }) async {
    if (query.trim().isEmpty) return const [];
    final body = await _search(query, 'playlists');
    return _collectionsFromRows(body, CollectionKind.playlist, 'VL', limit);
  }

  Future<List<Artist>> searchArtists(String query, {int limit = 12}) async {
    if (query.trim().isEmpty) return const [];
    final body = await _search(query, 'artists');
    final all = <Artist>[];
    final seen = <String>{};
    for (final row in _rows(body)) {
      final id = _browseId(row, 'UC');
      if (id == null || !seen.add(id)) continue;
      // Column 0 is the artist name; column 1 is "Artist • 414M monthly audience".
      final columns = _flexColumns(row);
      final name = columns.isEmpty ? '' : columns.first;
      if (name.isEmpty) continue;
      final parts = _metaParts(row);
      all.add(
        Artist(
          id: id,
          name: name,
          imageUrl: _thumb(row) ?? '',
          subtitle: parts.isEmpty ? '' : parts.join(' · '),
        ),
      );
      if (all.length >= limit * 3) break;
    }

    // YouTube's artist filter pads results with fan channels that merely repeat
    // the name ("Taylor Swift DV", "2 subscribers"). Drop those unless nothing
    // else matched, so a genuinely small artist still shows up.
    final notable = all.where((a) => !_isTinyChannel(a.subtitle)).toList();
    final pool = notable.isEmpty ? all : notable;
    pool.sort((a, b) => _artistRank(a, query).compareTo(_artistRank(b, query)));
    return pool.take(limit).toList();
  }

  static int _artistRank(Artist artist, String query) {
    final name = artist.name.toLowerCase();
    final q = query.trim().toLowerCase();
    if (name == q) return 0;
    if (name.startsWith(q)) return 1;
    if (name.contains(q)) return 2;
    return 3;
  }

  /// Matches subtitles such as "Artist · 812 subscriber(s)".
  static bool _isTinyChannel(String subtitle) {
    final match = RegExp(
      r'([\d.]+)\s*([KMB]?)\s*subscriber',
      caseSensitive: false,
    ).firstMatch(subtitle);
    if (match == null) return false;
    final value = double.tryParse(match.group(1)!) ?? 0;
    final scale = switch (match.group(2)?.toUpperCase()) {
      'K' => 1e3,
      'M' => 1e6,
      'B' => 1e9,
      _ => 1.0,
    };
    return value * scale < 1e4;
  }

  Future<SearchResults> searchAll(String query) async {
    if (query.trim().isEmpty) return const SearchResults();
    final songs = searchSongs(
      query,
      limit: 20,
    ).catchError((_) => const <Song>[]);
    final albums = searchAlbums(
      query,
      limit: 8,
    ).catchError((_) => const <Collection>[]);
    final artists = searchArtists(
      query,
      limit: 8,
    ).catchError((_) => const <Artist>[]);
    final playlists = searchPlaylists(
      query,
      limit: 8,
    ).catchError((_) => const <Collection>[]);
    final podcasts = searchPodcasts(
      query,
      limit: 6,
    ).catchError((_) => const <Collection>[]);

    return SearchResults(
      songs: await songs,
      albums: await albums,
      artists: await artists,
      playlists: await playlists,
      podcasts: await podcasts,
    );
  }

  // ---------------------------------------------------------------------------
  // Detail
  // ---------------------------------------------------------------------------

  Future<Collection?> getAlbum(String id) async {
    final body = await _browseCached(id);
    final header = _header(body);
    final songs = _songsFromRows(
      _rows(body),
      artistFallback: header.artist,
      albumFallback: header.title,
    );
    if (songs.isEmpty) return null;

    return Collection(
      id: id,
      title: header.title.isEmpty ? 'Album' : header.title,
      subtitle: header.meta,
      imageUrl: header.image,
      kind: CollectionKind.album,
      songs: songs,
      songCount: songs.length,
      year: _year(header.meta.split(' · ')),
      about: _cleanBio(header.description),
    );
  }

  Future<Collection?> getPlaylist(
    String id, {
    String? title,
    String? imageUrl,
  }) async {
    final browseId = id.startsWith('VL') ? id : 'VL$id';
    final body = await _browseCached(browseId);
    final header = _header(body);
    final songs = _songsFromRows(_rows(body));
    if (songs.isEmpty) return null;

    final resolved = header.title.isNotEmpty
        ? _cleanTitle(header.title)
        : (title ?? 'Playlist');
    return Collection(
      id: id,
      title: resolved,
      subtitle: header.meta,
      imageUrl: header.image.isNotEmpty ? header.image : (imageUrl ?? ''),
      kind: CollectionKind.playlist,
      songs: songs,
      songCount: songs.length,
      about: _cleanBio(header.description),
    );
  }

  Future<Collection?> getCollection(Collection collection) async {
    if (collection.songs.isNotEmpty) return collection;
    if (collection.id.startsWith('genre:')) return getGenreChart(collection);
    switch (collection.kind) {
      case CollectionKind.album:
        return getAlbum(collection.id);
      case CollectionKind.playlist:
      case CollectionKind.chart:
        // Chart cards carry a market in their id, so they resolve through the
        // Billboard-backed path (which itself falls back to the playlist).
        final market = _marketForId(collection.id);
        if (market != null && collection.kind == CollectionKind.chart) {
          final chart = await getSongChart(market);
          if (chart != null) return chart;
        }
        return getPlaylist(
          collection.id,
          title: collection.title,
          imageUrl: collection.imageUrl,
        );
      case CollectionKind.station:
        return _station(collection);
      case CollectionKind.video:
        // Video cards are ordinary `VL…` playlists behind the scenes.
        return getPlaylist(
          collection.id,
          title: collection.title,
          imageUrl: collection.imageUrl,
        );
    }
  }

  /// Resolves a station into a real YouTube Music radio.
  ///
  /// A station used to be nothing more than `searchSongs(query, 40)`, and search
  /// is deterministic: every tap replayed the same 40 tracks in the same order,
  /// so a station looped back to its first song forever. The radio endpoint
  /// (`next` with an `RDAMVM<videoId>` playlist) hands back a themed 50-song
  /// queue instead, and seeding it from a random match of the station's query
  /// makes each tap explore different material.
  Future<Collection> _station(Collection collection) async {
    final query = collection.stationQuery;
    var songs = const <Song>[];

    try {
      final seeds = await searchSongs(query, limit: 10);
      if (seeds.isNotEmpty) {
        final seed = seeds[_random.nextInt(seeds.length)];
        songs = await _radioSongs(seed.id, limit: 40);
      }
    } catch (_) {
      // Radio is best-effort; the search fallback below still produces a mix.
      songs = const <Song>[];
    }

    if (songs.isEmpty) {
      songs = List<Song>.of(await searchSongs(query, limit: 40))
        ..shuffle(_random);
    }
    return collection.withSongs(songs);
  }

  Future<List<Song>> _radioSongs(String videoId, {int limit = 40}) async {
    final body = await _mix('next', {
      'videoId': videoId,
      'playlistId': 'RDAMVM$videoId',
      'isAudioOnly': true,
    });
    return _songsFromPanels(body).take(limit).toList();
  }

  /// The endless queue YouTube Music builds around a single track.
  ///
  /// Used when a song is played out of a list: the seeds are followed by
  /// material of the same genre and popularity instead of the rest of the list
  /// in file order. Best-effort — an empty list means the caller keeps its own
  /// fallback rather than failing the tap.
  Future<List<Song>> songRadio(String videoId, {int limit = 40}) async {
    try {
      final songs = await _radioSongs(videoId, limit: limit);
      if (songs.isNotEmpty) return songs;
    } catch (_) {
      // Radio is best-effort; the caller falls back to the visible source.
    }

    // YouTube sometimes answers `next` with an empty queue for a valid song.
    // Rebuild the station from the dedicated radio playlist instead of making
    // the app look like it only knows three tracks.
    try {
      final body = await _browse('RDAMVM$videoId');
      final songs = _songsFromPanels(body).take(limit).toList();
      if (songs.isNotEmpty) return songs;
    } catch (_) {
      // Fall through to the visible-source fallback in PlayerController.
    }
    return const <Song>[];
  }

  Future<ArtistPage?> getArtist(String id) async {
    final page = await _artistPage(id);
    if (page == null) return null;

    // Channels that are really labels, publishers or auto-generated "Topic"
    // channels have a header but no shelves and no bio. Browsing them yields a
    // page with nothing but an avatar, which reads as a blank screen. Try to
    // find the real artist page under the same name first, and only report
    // failure if that also comes up empty.
    if (!page.isEmpty) return page;

    final match = await _realArtistFor(page.artist.name, exclude: id);
    return match ?? page;
  }

  /// Browses one artist id and returns whatever it holds, or `null` when the id
  /// is not an artist page at all.
  ///
  /// Section titles are localised ("Top songs" vs "Lagu teratas"), so shelves
  /// are read by position and payload shape, never by name.
  Future<ArtistPage?> _artistPage(String id) async {
    final body = await _browseCached(id);
    final header =
        _firstNode(body, 'musicImmersiveHeaderRenderer') ??
        _firstNode(body, 'musicResponsiveHeaderRenderer');
    if (header == null) return null;

    final name = _text(header['title']);
    if (name.isEmpty) return null;

    var bio = _cleanBio(_text(header['description']));
    var viewsText = '';
    final sections = <ArtistSection>[];

    final entries = _sectionEntries(body);
    if (entries == null) {
      // Defensive: a few artist ids come back with a bare shelf list instead of
      // the usual tabbed section list.
      for (final shelf in _shelves(body)) {
        if (shelf.items.isEmpty) continue;
        final collections = _twoRowCollections(shelf.items);
        if (collections.isEmpty) continue;
        sections.add(
          ArtistSection(title: shelf.title, collections: collections),
        );
      }
    } else {
      for (final entry in entries) {
        final shelf = entry['musicShelfRenderer'];
        if (shelf is Map) {
          final songs = _songsFromRows(
            _renderers(
              _mapsOf(shelf['contents']),
              'musicResponsiveListItemRenderer',
            ),
            artistFallback: name,
          );
          if (songs.isEmpty) continue;
          final seeAll = _seeAllOf(shelf['bottomEndpoint']);
          sections.add(
            ArtistSection(
              title: _text(shelf['title']),
              songs: songs,
              seeAllId: seeAll.id,
              seeAllParams: seeAll.params,
            ),
          );
          continue;
        }

        final carousel = entry['musicCarouselShelfRenderer'];
        if (carousel is Map) {
          final section = _carouselSection(
            Map<String, dynamic>.from(carousel),
            name,
          );
          if (section != null) sections.add(section);
          continue;
        }

        final about = entry['musicDescriptionShelfRenderer'];
        if (about is Map) {
          viewsText = _text(about['subheader']);
          if (bio.isEmpty) bio = _cleanBio(_text(about['description']));
        }
      }
    }

    // The hero thumbnail is a 16:9 crop; the `-p` flag pads it back into a
    // square, which is what the circular avatar needs.
    final raw = _rawThumb(header['thumbnail'] ?? header);
    return ArtistPage(
      artist: Artist(
        id: id,
        name: name,
        imageUrl: raw == null ? '' : _rendition(raw, '=w544-h544-p'),
        bannerUrl: raw == null ? '' : _rendition(raw, '=w1920-h1080-l90-rj'),
        subscriberText: _subscriberText(header),
        monthlyListeners: _text(header['monthlyListenerCount']),
      ),
      bio: bio,
      viewsText: viewsText,
      sections: sections,
      radioPlaylistId: _radioPlaylist(header),
    );
  }

  /// The first map found under [key] anywhere in the payload. Sections sit at a
  /// fixed path, but headers, endpoints and thumbnails do not, so they are
  /// looked up by renderer name instead of by position.
  static Map<String, dynamic>? _firstNode(Object? body, String key) {
    for (final node in _walk(body)) {
      final value = node[key];
      if (value is Map) return Map<String, dynamic>.from(value);
    }
    return null;
  }

  static List<Map<String, dynamic>> _mapsOf(Object? node) {
    if (node is! List) return const <Map<String, dynamic>>[];
    return node
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  /// Keeps the items that actually wrap [key], dropping the separators and
  /// continuation stubs that sit in the same list.
  static List<Map<String, dynamic>> _renderers(
    List<Map<String, dynamic>> items,
    String key,
  ) {
    final out = <Map<String, dynamic>>[];
    for (final item in items) {
      final value = item[key];
      if (value is Map) out.add(Map<String, dynamic>.from(value));
    }
    return out;
  }

  /// The artist page's section list, or `null` when the payload carries its
  /// shelves somewhere else (older ids ship a bare shelf array).
  static List<Map<String, dynamic>>? _sectionEntries(Object? body) {
    final column = _firstNode(body, 'singleColumnBrowseResultsRenderer');
    if (column == null) return null;
    final tabs = column['tabs'];
    if (tabs is! List || tabs.isEmpty) return null;
    final tab = tabs.first;
    if (tab is! Map) return null;
    final renderer = tab['tabRenderer'];
    if (renderer is! Map) return null;
    final content = renderer['content'];
    if (content is! Map) return null;
    final list = content['sectionListRenderer'];
    if (list is! Map) return null;
    final entries = _mapsOf(list['contents']);
    return entries.isEmpty ? null : entries;
  }

  /// Reads a "Show all" endpoint, keeping only the routes Aria can follow: a
  /// discography grid or a playlist. Artist channels advertise the same button
  /// with a `params` blob that no client endpoint accepts, so they are dropped
  /// rather than followed into an empty page.
  static ({String id, String params}) _seeAllOf(Object? endpoint) {
    const none = (id: '', params: '');
    if (endpoint is! Map) return none;
    for (final node in _walk(endpoint)) {
      final browse = node['browseEndpoint'];
      if (browse is! Map) continue;
      final id = browse['browseId'];
      if (id is! String || id.isEmpty) continue;

      var pageType = '';
      final configs = browse['browseEndpointContextSupportedConfigs'];
      if (configs is Map) {
        final music = configs['browseEndpointContextMusicConfig'];
        if (music is Map && music['pageType'] is String) {
          pageType = music['pageType'] as String;
        }
      }
      if (pageType != 'MUSIC_PAGE_TYPE_ARTIST_DISCOGRAPHY' &&
          pageType != 'MUSIC_PAGE_TYPE_PLAYLIST') {
        return none;
      }
      final params = browse['params'];
      return (id: id, params: params is String ? params : '');
    }
    return none;
  }

  /// Turns one carousel into a shelf of whichever single kind it holds. A
  /// carousel never mixes kinds, so the first recognisable item decides the
  /// shape of the whole shelf.
  static ArtistSection? _carouselSection(
    Map<String, dynamic> carousel,
    String artistName,
  ) {
    final contents = _mapsOf(carousel['contents']);
    if (contents.isEmpty) return null;

    var title = '';
    Object? moreContent;
    final header = carousel['header'];
    if (header is Map) {
      final basic = header['musicCarouselShelfBasicHeaderRenderer'];
      if (basic is Map) {
        title = _text(basic['title']);
        moreContent = basic['moreContentButton'];
      } else {
        title = _text(header['title']);
      }
    }
    final seeAll = _seeAllOf(moreContent);

    final videos = <Song>[];
    final artists = <Artist>[];
    final collectionItems = <Map<String, dynamic>>[];

    for (final item in contents) {
      final node = item['musicTwoRowItemRenderer'];
      if (node is! Map) continue;
      final itemTitle = _text(node['title']).trim();
      if (itemTitle.isEmpty) continue;

      final watch = _firstNode(node['navigationEndpoint'], 'watchEndpoint');
      final videoId = watch == null ? null : watch['videoId'];
      if (videoId is String && videoId.isNotEmpty) {
        videos.add(
          Song(
            id: videoId,
            title: itemTitle,
            artist: artistName,
            album: '',
            imageUrl: _thumb(node) ?? _fallbackArt(videoId),
            duration: Duration.zero,
            artistId: _browseId(node, 'UC') ?? '',
          ),
        );
        continue;
      }

      final browse = _firstNode(node['navigationEndpoint'], 'browseEndpoint');
      final browseId = browse == null ? null : browse['browseId'];
      if (browseId is! String || browseId.isEmpty) continue;

      if (browseId.startsWith('UC')) {
        final raw = _rawThumb(node['thumbnailRenderer'] ?? node);
        artists.add(
          Artist(
            id: browseId,
            name: itemTitle,
            imageUrl: raw == null ? '' : _rendition(raw, '=w544-h544-p'),
            subtitle: _text(node['subtitle']),
          ),
        );
        continue;
      }

      collectionItems.add(item);
    }

    final collections = _twoRowCollections(collectionItems);
    if (videos.isEmpty && artists.isEmpty && collections.isEmpty) return null;
    return ArtistSection(
      title: title,
      collections: collections,
      videos: videos,
      artists: artists,
      seeAllId: seeAll.id,
      seeAllParams: seeAll.params,
    );
  }

  /// The largest thumbnail behind [node], left exactly as the API wrote it.
  ///
  /// [upgradeArt] guesses a square box, which is wrong for the 16:9 hero crop,
  /// so callers that need a specific shape use [_rendition] on this instead.
  static String? _rawThumb(Object? node) {
    for (final n in _walk(node)) {
      final thumbs = n['thumbnails'];
      if (thumbs is! List || thumbs.isEmpty) continue;
      final last = thumbs.last;
      if (last is! Map) continue;
      final url = last['url'];
      if (url is String && url.isNotEmpty) return url;
    }
    return null;
  }

  /// Replaces the rendition token on a Google-hosted image URL.
  ///
  /// The yt3 CDN serves whatever box is asked for: `-l90-rj` scales the source
  /// to fit that box, while `-p` pads it out to the exact size, which is the
  /// only way to get a true square out of a 16:9 crop.
  static String _rendition(String url, String suffix) {
    if (url.isEmpty) return url;
    if (!url.contains('googleusercontent.com/') && !url.contains('yt3.')) {
      return url;
    }
    final eq = url.lastIndexOf('=');
    if (eq > 0) {
      final tail = url.substring(eq + 1);
      if (!tail.contains('/') && !tail.contains('?')) {
        return '${url.substring(0, eq)}$suffix';
      }
    }
    return url;
  }

  /// Subscriber count is localised text ("63,5 jt subscriber"), so it is kept
  /// as a string. The long form names the unit, the short one is a bare count.
  static String _subscriberText(Map header) {
    final button = header['subscriptionButton'];
    if (button is Map) {
      final renderer = button['subscribeButtonRenderer'];
      if (renderer is Map) {
        final long = _text(renderer['longSubscriberCountText']);
        if (long.isNotEmpty) return long;
        final short = _text(renderer['subscriberCountText']);
        if (short.isNotEmpty) return short;
      }
    }
    return _subscribers(header);
  }

  /// `RDEM…` playlist behind the "Mix" button.
  ///
  /// Some channels expose the radio as `watchPlaylistEndpoint`, others as a
  /// `watchEndpoint` carrying a `playlistId`; both name the same mix.
  static String _radioPlaylist(Map header) {
    final button = header['startRadioButton'];
    if (button is! Map) return '';
    for (final node in _walk(button)) {
      for (final key in const ['watchPlaylistEndpoint', 'watchEndpoint']) {
        final endpoint = node[key];
        if (endpoint is! Map) continue;
        final id = endpoint['playlistId'];
        if (id is String && id.isNotEmpty) return id;
      }
    }
    return '';
  }

  /// Items of the page's release grid. Discography pages list every album,
  /// single and EP in one `gridRenderer` rather than in rows.
  static List<Map<String, dynamic>> _gridItems(Object? body) {
    final grid = _firstNode(body, 'gridRenderer');
    if (grid == null) return const <Map<String, dynamic>>[];
    return _mapsOf(grid['items']);
  }

  /// Artist bios end with a Wikipedia credit and a bare promo link, both of
  /// which read as garbage inside a paragraph. The credit can sit in its own
  /// run or inside the body text, so it is cut textually.
  static String _cleanBio(String text) {
    var value = text.trim();
    for (final marker in const ['Dari Wikipedia', 'From Wikipedia']) {
      final at = value.indexOf(marker);
      if (at > 0) {
        value = value.substring(0, at);
        break;
      }
    }

    final lines = value.split('\n');
    while (lines.isNotEmpty) {
      final last = lines.last.trim();
      if (last.isEmpty) {
        lines.removeLast();
        continue;
      }
      // A line with no spaces but a dot is a bare host name ("Taylor.lnk.to").
      if (last.contains(' ') || !last.contains('.')) break;
      lines.removeLast();
    }
    return lines.join('\n').trim();
  }

  /// Grid behind a shelf's "See all". The discography page (`MPADU…`) lists
  /// every release in one grid; passing the shelf's own params narrows it to
  /// albums or to singles and EPs.
  Future<List<Collection>> getArtistShelf(
    String browseId, {
    String params = '',
  }) async {
    final body = params.isEmpty
        ? await _browse(browseId)
        : await _mix('browse', {'browseId': browseId, 'params': params});
    return _twoRowCollections(_gridItems(body));
  }

  /// Artist radio. The page ships an `RDEM…` playlist that the `next` endpoint
  /// expands into a themed queue.
  Future<List<Song>> artistRadio(String playlistId, {int limit = 50}) async {
    if (playlistId.isEmpty) return const [];
    final body = await _mix('next', {'playlistId': playlistId});
    return _songsFromPanels(body).take(limit).toList();
  }

  /// Searches for an artist with the same name and returns its page when that
  /// page actually holds shelves or a bio.
  Future<ArtistPage?> _realArtistFor(
    String name, {
    required String exclude,
  }) async {
    try {
      final results = await searchArtists(name, limit: 5);
      final wanted = name.trim().toLowerCase();
      for (final artist in results) {
        if (artist.id == exclude) continue;
        if (artist.name.trim().toLowerCase() != wanted) continue;
        final page = await _artistPage(artist.id);
        if (page == null || page.isEmpty) continue;
        return page;
      }
    } catch (_) {
      // A failed heal is not worth surfacing; the caller decides what to show.
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Lyrics
  // ---------------------------------------------------------------------------

  /// Fetches the words for a track, or `null` when YouTube Music holds none.
  ///
  /// The words sit behind their own browse id that only [next] exposes when it
  /// is asked for lyrics. That id has to be located by page type: the tab's
  /// title is translated, and in some markets it is not a music tab at all.
  Future<Lyrics?> getLyrics(String videoId) async {
    if (videoId.isEmpty) return null;
    final hit = _lyricsCache[videoId];
    if (hit != null && DateTime.now().difference(hit.at) < _lyricsTtl) {
      return hit.lyrics;
    }

    Lyrics? lyrics;
    try {
      final body = await _mix('next', {
        'videoId': videoId,
        'enableLyrics': true,
      });
      final browseId = _lyricsBrowseId(body);
      if (browseId != null) {
        lyrics = _parseLyrics(await _browse(browseId));
      }
    } catch (_) {
      // Instrumentals and uploads have no lyrics tab; that is not an error the
      // listener needs to see.
    }

    if (_lyricsCache.length >= _lyricsCacheLimit) {
      _lyricsCache.removeWhere(
        (_, e) => DateTime.now().difference(e.at) > _lyricsTtl,
      );
      if (_lyricsCache.length >= _lyricsCacheLimit) _lyricsCache.clear();
    }
    _lyricsCache[videoId] = (at: DateTime.now(), lyrics: lyrics);
    return lyrics;
  }

  static String? _lyricsBrowseId(Map<String, dynamic> body) {
    for (final node in _walk(body)) {
      final endpoint = node['browseEndpoint'];
      if (endpoint is! Map) continue;
      final configs = endpoint['browseEndpointContextSupportedConfigs'];
      if (configs is! Map) continue;
      final music = configs['browseEndpointContextMusicConfig'];
      if (music is! Map) continue;
      if (music['pageType'] != 'MUSIC_PAGE_TYPE_TRACK_LYRICS') continue;
      final id = endpoint['browseId'];
      if (id is String && id.isNotEmpty) return id;
    }
    return null;
  }

  static Lyrics? _parseLyrics(Map<String, dynamic> body) {
    for (final node in _walk(body)) {
      final shelf = node['musicDescriptionShelfRenderer'];
      if (shelf is! Map) continue;
      final text = _plain(shelf['description']);
      if (text.trim().isEmpty) continue;
      return Lyrics(text: text, attribution: _plain(shelf['footer']).trim());
    }
    return null;
  }

  /// Like [_text], but keeps the line breaks that lyrics are written with.
  static String _plain(Object? node) {
    if (node is! Map) return '';
    final simple = node['simpleText'];
    if (simple is String) return simple;
    final runs = node['runs'];
    if (runs is List) {
      return runs
          .map((r) => r is Map ? (r['text'] as String? ?? '') : '')
          .join();
    }
    return '';
  }

  // ---------------------------------------------------------------------------
  // Playback
  // ---------------------------------------------------------------------------

  Future<String?> streamUrl(Song song, {bool force = false}) async {
    if (!force) {
      final cached = _streams[song.id];
      if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
        return cached.url;
      }
    }
    _streams.remove(song.id);

    final url = await _resolveStream(song.id);
    if (url == null) return null;
    _streams[song.id] = (
      url: url,
      expiresAt: DateTime.now().add(const Duration(hours: 5)),
    );
    return url;
  }

  /// The progressive (audio+video in one file) stream for [song].
  ///
  /// Only the un-DASHed `formats` list carries muxed streams, and those cap at
  /// 720p — the 1080p and 4K renditions exist only as video-only
  /// `adaptiveFormats`, which would need a second player to render alongside
  /// the audio. 720p is therefore the honest ceiling for the in-app video view;
  /// [_pickVideoUrl] still prefers the highest rendition present, so a future
  /// muxed 1080p stream is used automatically.
  ///
  /// Returns null for a track with no video — most album tracks are
  /// audio-only ("art tracks"), and the caller shows artwork instead.
  Future<String?> videoUrl(Song song, {bool force = false}) async {
    if (!force) {
      final cached = _videos[song.id];
      if (cached != null && cached.expiresAt.isAfter(DateTime.now())) {
        return cached.url;
      }
    }
    _videos.remove(song.id);

    final body = await _playerRequest(song.id, await _visitor());
    var url = body == null ? null : _pickVideoUrl(body);
    if (url == null) {
      final fallback = await _playerRequest(song.id, null);
      url = fallback == null ? null : _pickVideoUrl(fallback);
    }
    if (url == null) return null;
    _videos[song.id] = (
      url: url,
      expiresAt: DateTime.now().add(const Duration(hours: 5)),
    );
    return url;
  }

  /// True when the track actually has a picture worth showing.
  ///
  /// Art tracks carry a video stream too (the still cover art), so a stream
  /// alone proves nothing. YouTube labels those `MUSIC_VIDEO_TYPE_ATV` in
  /// `videoDetails`, which is the reliable signal.
  Future<bool> hasVideo(Song song) async {
    final cached = _hasVideo[song.id];
    if (cached != null) return cached;
    final body = await _playerRequest(song.id, await _visitor());
    if (body == null) return false;
    return _hasVideo[song.id] =
        _pickVideoUrl(body) != null && !_isArtTrack(body);
  }

  static bool _isArtTrack(Map body) {
    for (final node in _walk(body)) {
      final details = node['videoDetails'];
      if (details is! Map) continue;
      final type = details['musicVideoType'];
      if (type is String) return type == 'MUSIC_VIDEO_TYPE_ATV';
    }
    return false;
  }

  /// WebVTT captions, or null when the video has none.
  ///
  /// The timed-text list in the player response is preferred because it carries
  /// the readable language names. `captionTracks` is the fallback: it is the
  /// same data, just with bare language codes.
  Future<String?> captionVtt(Song song, {String? language}) async {
    final tracks = await _captionTracks(song);
    if (tracks.isEmpty) return null;
    String? url;
    if (language != null && language.isNotEmpty) {
      for (final track in tracks) {
        if (track.lang.toLowerCase() == language.toLowerCase()) {
          url = track.url;
          break;
        }
      }
    }
    url ??= tracks.first.url;
    if (url.isEmpty) return null;
    try {
      final res = await _client
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      // A caption endpoint can answer XML even when asked for VTT; the parser
      // detects the format from the content, so this stays honest either way.
      return utf8.decode(res.bodyBytes, allowMalformed: true);
    } catch (_) {
      return null;
    }
  }

  /// Every caption track the video offers, best first.
  Future<List<({String lang, String label, String url})>> captionLanguages(
    Song song,
  ) async {
    final tracks = await _captionTracks(song);
    return [
      for (final track in tracks)
        (lang: track.lang, label: track.label, url: track.url),
    ];
  }

  Future<List<({String lang, String label, String url})>> _captionTracks(
    Song song,
  ) async {
    final cached = _captions[song.id];
    if (cached != null) return cached;
    final body = await _playerRequest(song.id, await _visitor());
    if (body == null) return const [];
    return _captions[song.id] = _parseCaptions(body);
  }

  static List<({String lang, String label, String url})> _parseCaptions(
    Map body,
  ) {
    final out = <({String lang, String label, String url})>[];
    final seen = <String>{};

    for (final node in _walk(body)) {
      final list = node['captionTracks'];
      if (list is! List) continue;
      for (final entry in list.whereType<Map>()) {
        final base = entry['baseUrl'];
        if (base is! String || base.isEmpty) continue;
        // `languageCode` is normally present; when it is not, the `lang=`
        // parameter in the URL still names the language, and that is what the
        // download would implicitly ask for anyway.
        var code = '${entry['languageCode'] ?? ''}'.trim();
        if (code.isEmpty) code = _langFromUrl(base);
        final name = '${entry['name']?['simpleText'] ?? entry['name'] ?? ''}'
            .trim();
        final key = '$code|$base';
        if (!seen.add(key)) continue;
        out.add((
          lang: code.isEmpty ? 'und' : code,
          label: name.isNotEmpty ? name : (code.isEmpty ? 'Subtitles' : code),
          url: base,
        ));
      }
    }
    // `&fmt=vtt` is a no-op unless the endpoint honours it, but it costs
    // nothing and saves a parse when it does. The separator depends on whether
    // the base URL already carries a query string.
    return [
      for (final track in out)
        (
          lang: track.lang,
          label: track.label,
          url: '${track.url}${track.url.contains('?') ? '&' : '?'}fmt=vtt',
        ),
    ];
  }

  /// The `lang` query parameter of a caption URL, or `''` when absent.
  static String _langFromUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return '';
    final lang = uri.queryParameters['lang'] ?? uri.queryParameters['tlang'];
    return lang?.trim() ?? '';
  }

  /// The highest-quality **muxed** rendition, i.e. one that carries both audio
  /// and video in a single file.
  static String? _pickVideoUrl(Map body) {
    final data = body['streamingData'];
    if (data is! Map) return null;
    final formats = data['formats'];
    if (formats is! List) return null;

    final playable = formats.whereType<Map>().where((f) {
      final mime = f['mimeType'] as String? ?? '';
      return mime.startsWith('video/') && f['url'] is String;
    }).toList();
    if (playable.isEmpty) return null;

    int score(Map f) {
      final height = (f['height'] as num?)?.toInt() ?? 0;
      final bitrate = (f['bitrate'] as num?)?.toInt() ?? 0;
      // MP4/H.264 plays everywhere without platform codec risk; VP9/WebM does
      // not, so a 720p MP4 beats a 720p VP9.
      final mp4 = (f['mimeType'] as String? ?? '').contains('mp4') ? 1 : 0;
      return mp4 * 10000000 + height * 1000 + (bitrate ~/ 1000);
    }

    playable.sort((a, b) => score(b).compareTo(score(a)));
    return playable.first['url'] as String?;
  }

  /// Warms the URL cache for the tracks most likely to play next.
  void prefetch(Iterable<Song> songs) {
    for (final song in songs) {
      final cached = _streams[song.id];
      if (cached != null && cached.expiresAt.isAfter(DateTime.now())) continue;
      unawaited(
        _resolveStream(song.id)
            .then((url) {
              if (url == null) return;
              _streams[song.id] = (
                url: url,
                expiresAt: DateTime.now().add(const Duration(hours: 5)),
              );
            })
            .catchError((_) {}),
      );
    }
  }

  Future<String?> _resolveStream(String videoId) async {
    // A visitor id can go stale, which surfaces as LOGIN_REQUIRED. A fresh one
    // usually fixes it, so try twice before falling back.
    for (var attempt = 0; attempt < 2; attempt++) {
      final visitor = await _visitor();
      if (visitor == null) break;
      final body = await _playerRequest(videoId, visitor);
      final url = body == null ? null : _pickAudioUrl(body);
      if (url != null) return url;
    }

    // The visitor-tagged visionOS call is the only recipe that yields
    // ungated ranges, but it can still fail. The ANDROID client is kept as a
    // last resort: it plays, though only the head of the track.
    final fallback = await _playerRequest(videoId, null);
    return fallback == null ? null : _pickAudioUrl(fallback);
  }

  /// One-shot visitor id shared by playback requests.
  Future<String?> _visitor() {
    final cached = _visitorData;
    if (cached != null) return Future.value(cached);
    return _visitorPending ??= _fetchVisitor().whenComplete(
      () => _visitorPending = null,
    );
  }

  Future<String?> _fetchVisitor() async {
    try {
      final res = await _client
          .get(
            Uri.parse('https://www.youtube.com/'),
            headers: const {
              'User-Agent': _visionAgent,
              'Accept-Language': 'en-US,en;q=0.9',
            },
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      final html = utf8.decode(res.bodyBytes, allowMalformed: true);
      final match =
          RegExp(r'"VISITOR_DATA":"([^"]+)"').firstMatch(html) ??
          RegExp(r'"visitorData":"([^"]+)"').firstMatch(html);
      final value = match?.group(1);
      if (value == null || value.isEmpty) return null;
      return _visitorData = value;
    } catch (_) {
      return null;
    }
  }

  Future<Map?> _playerRequest(String videoId, String? visitor) async {
    final vision = visitor != null;
    try {
      final res = await _client
          .post(
            Uri.parse(
              'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
            ),
            headers: {
              'Content-Type': 'application/json',
              'User-Agent': vision ? _visionAgent : _androidAgent,
              'X-Goog-Api-Format-Version': '2',
              if (vision) ...{
                'Origin': 'https://www.youtube.com',
                'X-Goog-Visitor-Id': visitor,
                'X-YouTube-Client-Name': '101',
                'X-YouTube-Client-Version': _visionVersion,
              },
            },
            body: jsonEncode({
              'context': {
                'client': vision
                    ? {
                        'clientName': 'VISIONOS',
                        'clientVersion': _visionVersion,
                        'deviceMake': 'Apple',
                        'deviceModel': 'RealityDevice17,1',
                        'osName': 'visionOS',
                        'osVersion': '26.5.23O471',
                        'userAgent': _visionAgent,
                        'hl': _language,
                        'gl': country,
                      }
                    : {
                        'clientName': 'ANDROID',
                        'clientVersion': _androidVersion,
                        'androidSdkVersion': 30,
                        'userAgent': _androidAgent,
                        'hl': _language,
                        'gl': country,
                        'osName': 'Android',
                        'osVersion': '11',
                        'utcOffsetMinutes': 0,
                      },
              },
              'videoId': videoId,
              'contentCheckOk': true,
              'racyCheckOk': true,
            }),
          )
          .timeout(const Duration(seconds: 15));

      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is! Map) return null;

      final status = decoded['playabilityStatus'];
      if (status is Map && status['status'] != 'OK') {
        // A stale visitor id turns into LOGIN_REQUIRED; drop it so the
        // next track re-fetches.
        if (vision) _visitorData = null;
        return null;
      }
      return decoded;
    } catch (_) {
      return null;
    }
  }

  static String? _pickAudioUrl(Map body) {
    final data = body['streamingData'];
    if (data is! Map) return null;

    final formats = <Map>[
      if (data['adaptiveFormats'] is List)
        ...(data['adaptiveFormats'] as List).whereType<Map>(),
      if (data['formats'] is List)
        ...(data['formats'] as List).whereType<Map>(),
    ];

    final audio = formats.where((f) {
      final mime = f['mimeType'] as String? ?? '';
      return mime.contains('audio') && f['url'] is String;
    }).toList();
    if (audio.isEmpty) return null;

    int score(Map f) {
      final bitrate = (f['bitrate'] as num?)?.toInt() ?? 0;
      final mime = f['mimeType'] as String? ?? '';
      // AAC/mp4 decodes on every Android and iOS build without relying on
      // platform Opus support, so it always wins over a slightly higher
      // bitrate WebM/Opus stream.
      return (mime.contains('mp4') ? 1000000 : 0) + bitrate;
    }

    audio.sort((a, b) => score(b).compareTo(score(a)));
    return audio.first['url'] as String?;
  }

  // ---------------------------------------------------------------------------
  // Parsing helpers
  // ---------------------------------------------------------------------------

  static Iterable<Map<String, dynamic>> _walk(Object? node) sync* {
    if (node is Map<String, dynamic>) {
      yield node;
      for (final value in node.values) {
        yield* _walk(value);
      }
    } else if (node is Map) {
      final map = Map<String, dynamic>.from(node);
      yield map;
      for (final value in map.values) {
        yield* _walk(value);
      }
    } else if (node is List) {
      for (final value in node) {
        yield* _walk(value);
      }
    }
  }

  static String _text(Object? node) {
    if (node is! Map) return '';
    final simple = node['simpleText'];
    if (simple is String) return simple.trim();
    final runs = node['runs'];
    if (runs is List) {
      return runs
          .map((r) => r is Map ? (r['text'] as String? ?? '') : '')
          .join()
          .trim();
    }
    return '';
  }

  static String? _thumb(Object? node) {
    for (final n in _walk(node)) {
      final thumbs = n['thumbnails'];
      if (thumbs is List && thumbs.isNotEmpty) {
        final last = thumbs.last;
        if (last is Map && last['url'] is String) {
          return upgradeArt(last['url'] as String);
        }
      }
    }
    return null;
  }

  /// InnerTube only ever hands out one 400x225 thumbnail per row, which looks
  /// blurry once it is drawn at full width on a 1200px phone. Both CDNs expose
  /// larger renditions behind the same path, so rewrite the URL instead of
  /// requesting more data from the API.
  static String upgradeArt(String url) {
    if (url.isEmpty) return url;

    // Billboard's CDN ships the same artwork at a few fixed sizes. The chart
    // markup points at 180/344, which is visibly soft once it fills a card on
    // a 3x phone. 480 is the largest rendition that still returns 200; bigger
    // ones are 403, so this is the ceiling rather than an arbitrary pick.
    if (url.contains('charts-static.billboard.com/')) {
      final sized = RegExp(
        r'^(.*)-\d+x\d+(\.(?:jpe?g|png|webp))$',
      ).firstMatch(url);
      if (sized != null) {
        return '${sized.group(1)}-480x480${sized.group(2)}';
      }
      return url;
    }

    final video = RegExp(
      r'^(https?://i\.ytimg\.com/vi/[^/]+)/',
    ).firstMatch(url);
    if (video != null) {
      final base = video.group(1)!;
      final file = url.substring(base.length + 1);
      if (file.startsWith('maxresdefault')) return url;
      return '$base/maxresdefault.jpg';
    }

    if (url.contains('googleusercontent.com/')) {
      final eq = url.lastIndexOf('=');
      if (eq > 0 && !url.substring(eq).contains('/')) {
        return '${url.substring(0, eq)}=w1440-h1440-l90-rj';
      }
      return url;
    }

    return url;
  }

  static String? _browseId(Object? node, String prefix) {
    for (final n in _walk(node)) {
      final id = n['browseId'];
      if (id is String && id.startsWith(prefix)) return id;
    }
    return null;
  }

  static String? _videoId(Object? node) {
    for (final n in _walk(node)) {
      final data = n['playlistItemData'];
      if (data is Map && data['videoId'] is String) {
        return data['videoId'] as String;
      }
    }
    for (final n in _walk(node)) {
      final id = n['videoId'];
      if (id is String && id.length == 11) return id;
    }
    return null;
  }

  /// Parses the `playlistPanelVideoRenderer` queue that the radio endpoint
  /// returns. Panel entries carry a slightly different shape from the list rows
  /// used everywhere else (`longBylineText` instead of flex columns), so they
  /// get their own parser rather than being forced through [_songsFromRows].
  static List<Song> _songsFromPanels(Object? body) {
    final songs = <Song>[];
    final seen = <String>{};
    for (final node in _walk(body)) {
      final panel = node['playlistPanelVideoRenderer'];
      if (panel is! Map) continue;
      final map = Map<String, dynamic>.from(panel);

      final id = map['videoId'];
      if (id is! String || id.isEmpty || !seen.add(id)) continue;

      final title = _text(map['title']);
      if (title.isEmpty) continue;

      final type = _videoType(map);
      if (type != null && _rejectedVideoTypes.contains(type)) continue;

      final byline = _text(map['longBylineText']).split('•');
      final artist = byline.isNotEmpty ? byline.first.trim() : '';
      final album = byline.length > 1 ? byline[1].trim() : '';

      final duration = _parseDuration(_text(map['lengthText']));

      songs.add(
        Song(
          id: id,
          title: title,
          artist: artist,
          album: album,
          imageUrl: _thumb(map) ?? _fallbackArt(id),
          duration: duration ?? Duration.zero,
          albumId: _browseId(map, 'MPRE') ?? '',
          artistId: _browseId(map, 'UC') ?? '',
        ),
      );
    }
    return songs;
  }

  static List<Map<String, dynamic>> _rows(Object? body) {
    final rows = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final node in _walk(body)) {
      final row = node['musicResponsiveListItemRenderer'];
      if (row is! Map) continue;
      final map = Map<String, dynamic>.from(row);
      final id = _videoId(map);
      final key = id ?? '${rows.length}';
      if (id != null && !seen.add(key)) continue;
      rows.add(map);
    }
    return rows;
  }

  static List<_Shelf> _shelves(Object? body) {
    final shelves = <_Shelf>[];
    for (final node in _walk(body)) {
      final carousel = node['musicCarouselShelfRenderer'];
      if (carousel is Map) {
        final contents = carousel['contents'];
        if (contents is! List) continue;
        shelves.add(
          _Shelf(
            title: _shelfTitle(carousel),
            items: contents
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList(),
          ),
        );
        continue;
      }
      final shelf = node['musicShelfRenderer'];
      if (shelf is Map) {
        final contents = shelf['contents'];
        if (contents is! List) continue;
        shelves.add(
          _Shelf(
            title: _shelfTitle(shelf),
            items: contents
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList(),
          ),
        );
      }
    }
    return shelves;
  }

  static String _shelfTitle(Map shelf) {
    final header = shelf['header'];
    if (header is! Map) return '';
    final basic =
        header['musicCarouselShelfBasicHeaderRenderer'] ??
        header['musicShelfBasicHeaderRenderer'];
    if (basic is Map) return _text(basic['title']);
    return _text(header['title']);
  }

  static List<String> _flexColumns(Map row) {
    final columns = row['flexColumns'];
    if (columns is! List) return const [];
    final out = <String>[];
    for (final column in columns) {
      if (column is! Map) continue;
      final value = column.values.isEmpty ? null : column.values.first;
      if (value is Map) out.add(_text(value['text']));
    }
    return out;
  }

  static String _fixedColumn(Map row) {
    final columns = row['fixedColumns'];
    if (columns is! List) return '';
    for (final column in columns) {
      if (column is! Map) continue;
      final value = column.values.isEmpty ? null : column.values.first;
      if (value is Map) {
        final text = _text(value['text']);
        if (text.isNotEmpty) return text;
      }
    }
    return '';
  }

  /// YouTube Music renders durations as `3:33` in most locales but as `3.33`
  /// in some (Indonesian, for one), so both separators are accepted.
  static final _durationPattern = RegExp(r'^(\d+)[:.](\d{2})(?:[:.](\d{2}))?$');

  static Duration? _parseDuration(String value) {
    final match = _durationPattern.firstMatch(value.trim());
    if (match == null) return null;
    final first = int.parse(match.group(1)!);
    final second = int.parse(match.group(2)!);
    final third = match.group(3);
    if (third == null) return Duration(minutes: first, seconds: second);
    return Duration(hours: first, minutes: second, seconds: int.parse(third));
  }

  /// [fixedColumns] only carries the duration on some row shapes, and
  /// [_metaParts] drops duration chunks while it builds the artist/album
  /// list, so the raw flex columns have to be scanned here instead.
  static Duration _durationOf(Map row) {
    final fixed = _parseDuration(_fixedColumn(row));
    if (fixed != null) return fixed;
    final columns = _flexColumns(row);
    for (var i = 1; i < columns.length; i++) {
      for (final chunk in columns[i].split('•')) {
        final parsed = _parseDuration(chunk);
        if (parsed != null) return parsed;
      }
    }
    return Duration.zero;
  }

  static bool _isNoise(String value) {
    final lower = value.toLowerCase();
    // Play and view counts are localised ("898M plays", "898 jt pemutaran",
    // "5,6 jt x ditonton") and must never be mistaken for an artist or album
    // name. Matching the unit word survives the number formatting.
    return lower.endsWith(' plays') ||
        lower.endsWith(' views') ||
        lower.contains('pemutaran') ||
        lower.contains('ditonton') ||
        lower == 'explicit' ||
        lower == 'e' ||
        lower == 'video' ||
        lower == 'song';
  }

  /// Video types that are *not* releases: user uploads (lyric videos, random
  /// YouTube clips, hour-long compilations) and podcast episodes. Official
  /// label audio and official music videos are kept, because YouTube Music
  /// serves their audio stream.
  static const _rejectedVideoTypes = <String>{
    'MUSIC_VIDEO_TYPE_UGC',
    'MUSIC_VIDEO_TYPE_PODCAST_EPISODE',
    'MUSIC_VIDEO_TYPE_UNKNOWN',
  };

  static String? _videoType(Map row) {
    for (final node in _walk(row)) {
      final type = node['musicVideoType'];
      if (type is String && type.isNotEmpty) return type;
    }
    return null;
  }

  static List<String> _metaParts(Map row) {
    final columns = _flexColumns(row);
    if (columns.isEmpty) return const [];
    final parts = <String>[];
    for (var i = 1; i < columns.length; i++) {
      for (final chunk in columns[i].split('•')) {
        final value = chunk.trim();
        if (value.isEmpty) continue;
        if (_parseDuration(value) != null) continue;
        if (_isNoise(value)) continue;
        parts.add(value);
      }
    }
    return parts;
  }

  static List<Song> _songsFromRows(
    List<Map<String, dynamic>> rows, {
    String artistFallback = '',
    String albumFallback = '',
  }) {
    final songs = <Song>[];
    for (final row in rows) {
      final columns = _flexColumns(row);
      if (columns.isEmpty) continue;
      final title = columns.first;
      if (title.isEmpty) continue;

      final id = _videoId(row);
      if (id == null) continue;

      final videoType = _videoType(row);
      if (videoType != null && _rejectedVideoTypes.contains(videoType)) {
        continue;
      }

      final parts = _metaParts(row);
      var artist = artistFallback;
      var album = albumFallback;
      if (parts.isNotEmpty) artist = parts.first;
      if (parts.length > 1) album = parts[1];

      final duration = _durationOf(row);

      songs.add(
        Song(
          id: id,
          title: title,
          artist: artist,
          album: album,
          imageUrl: _thumb(row) ?? _fallbackArt(id),
          duration: duration,
          albumId: _browseId(row, 'MPRE') ?? '',
          artistId: _browseId(row, 'UC') ?? '',
        ),
      );
    }
    return songs;
  }

  static String _fallbackArt(String videoId) =>
      'https://i.ytimg.com/vi/$videoId/maxresdefault.jpg';

  static String _browseParams(Object? node) {
    for (final n in _walk(node)) {
      final params = n['params'];
      if (params is String && params.isNotEmpty) return params;
    }
    return '';
  }

  static String? _anyBrowseId(Object? node) {
    for (final n in _walk(node)) {
      final id = n['browseId'];
      if (id is String && id.isNotEmpty) return id;
    }
    return null;
  }

  /// Two-row items (`musicTwoRowItemRenderer`) are the shape every playlist
  /// grid uses: mood pages, the channel's shows shelf, and the decades genre
  /// pages. They are not songs, so they become [Collection]s.
  static List<Collection> _twoRowCollections(List<Map<String, dynamic>> items) {
    final out = <Collection>[];
    final seen = <String>{};
    for (final item in items) {
      final node = item['musicTwoRowItemRenderer'];
      if (node is! Map) continue;

      final raw = _anyBrowseId(node);
      if (raw == null || !seen.add(raw)) continue;

      // Titles routinely carry a trailing space ("Hits Café "), which shows up
      // as a ragged right edge in every card.
      final title = _text(node['title']).trim();
      if (title.isEmpty) continue;

      final subtitle = _text(node['subtitle']);
      out.add(
        Collection(
          // A podcast series has no playlist browse id, so it is tagged here
          // and routed to the show screen instead.
          id: raw.startsWith('MPSPPL') ? 'podcast:$raw' : raw,
          title: title,
          subtitle: subtitle.replaceAll('•', '·'),
          imageUrl: _thumb(node) ?? '',
          kind: raw.startsWith('MPRE')
              ? CollectionKind.album
              : CollectionKind.playlist,
          songCount: _songCount(
            subtitle.split('•').map((e) => e.trim()).toList(),
          ),
        ),
      );
    }
    return out;
  }

  /// Podcast episodes use `musicMultiRowListItemRenderer`, whose duration is a
  /// word form ("9 min 6 sec") rather than a clock, and whose video type is
  /// rejected everywhere else as a podcast episode.
  static List<PodcastEpisode> _episodes(Object? body) {
    final out = <PodcastEpisode>[];
    final seen = <String>{};
    for (final node in _walk(body)) {
      final row = node['musicMultiRowListItemRenderer'];
      if (row is! Map) continue;

      final id = _videoId(row);
      if (id == null || !seen.add(id)) continue;

      final title = _text(row['title']);
      if (title.isEmpty) continue;

      final meta = _text(
        row['subtitle'],
      ).split('•').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

      out.add(
        PodcastEpisode(
          song: Song(
            id: id,
            title: title,
            artist: '',
            album: '',
            imageUrl: _thumb(row) ?? _fallbackArt(id),
            duration: _parseWordDuration(_durationText(row)) ?? Duration.zero,
          ),
          date: meta.isEmpty ? '' : meta.last,
          description: _text(row['description']),
        ),
      );
    }
    return out;
  }

  static String _durationText(Map row) {
    for (final node in _walk(row)) {
      final progress = node['musicPlaybackProgressRenderer'];
      if (progress is Map) return _text(progress['durationText']);
    }
    return '';
  }

  static final _wordDurationPart = RegExp(
    r'(\d+)\s*(hours?|hrs?|minutes?|mins?|seconds?|secs?)',
  );

  static Duration? _parseWordDuration(String value) {
    if (value.trim().isEmpty) return null;
    var matched = false;
    var total = Duration.zero;
    for (final match in _wordDurationPart.allMatches(value.toLowerCase())) {
      final count = int.parse(match.group(1)!);
      matched = true;
      total += switch (match.group(2)!.substring(0, 3)) {
        'hou' || 'hr' => Duration(hours: count),
        'min' => Duration(minutes: count),
        _ => Duration(seconds: count),
      };
    }
    return matched ? total : null;
  }

  static String _subscribers(Object? body) {
    for (final node in _walk(body)) {
      final button = node['subscribeButtonRenderer'];
      if (button is! Map) continue;
      final count = _text(button['subscriberCountText']);
      if (count.isNotEmpty) return count;
    }
    return '';
  }

  static List<Collection> _collectionsFromRows(
    Map<String, dynamic> body,
    CollectionKind kind,
    String prefix,
    int limit,
  ) {
    final out = <Collection>[];
    final seen = <String>{};
    for (final row in _rows(body)) {
      final id = _browseId(row, prefix);
      if (id == null || !seen.add(id)) continue;
      final columns = _flexColumns(row);
      if (columns.isEmpty || columns.first.isEmpty) continue;

      final parts = _metaParts(row);
      out.add(
        Collection(
          id: id,
          title: columns.first,
          subtitle: parts.join(' · '),
          imageUrl: _thumb(row) ?? '',
          kind: kind,
          songCount: _songCount(parts),
          year: _year(parts),
        ),
      );
      if (out.length == limit) break;
    }
    return out;
  }

  static int _songCount(List<String> parts) {
    for (final part in parts) {
      final match = RegExp(r'^(\d+)\s+(songs?|tracks?)$').firstMatch(part);
      if (match != null) return int.parse(match.group(1)!);
    }
    return 0;
  }

  static String _year(List<String> parts) {
    for (final part in parts) {
      if (RegExp(r'^(19|20)\d{2}$').hasMatch(part)) return part;
    }
    return '';
  }

  static _Header _header(Object? body) {
    for (final node in _walk(body)) {
      for (final key in const [
        'musicResponsiveHeaderRenderer',
        'musicDetailHeaderRenderer',
        'musicEditablePlaylistDetailHeaderRenderer',
        'musicImmersiveHeaderRenderer',
        'musicVisualHeaderRenderer',
        // Discography pages (`MPADU…`) carry a title-only header, and without
        // this case their "See all" page renders with no title at all.
        'musicHeaderRenderer',
      ]) {
        final header = node[key];
        if (header is! Map) continue;

        final title = _text(header['title']);
        if (title.isEmpty) continue;

        return _Header(
          title: title,
          meta: _joinMeta([
            _text(header['subtitle']),
            _text(header['secondSubtitle']),
          ]),
          artist: _text(header['straplineTextOne']),
          image: _thumb(header['thumbnail'] ?? header) ?? '',
          description: _text(header['description']),
        );
      }
    }
    return const _Header();
  }

  static String _joinMeta(List<String> values) {
    final parts = <String>[];
    for (final value in values) {
      for (final chunk in value.split('•')) {
        final trimmed = chunk.trim();
        if (trimmed.isEmpty) continue;
        if (parts.contains(trimmed)) continue;
        parts.add(trimmed);
      }
    }
    return parts.join(' · ');
  }

  static String _cleanTitle(String raw) {
    var title = raw.trim();
    for (final region in ariaRegions) {
      for (final sep in const [' - ', ' ']) {
        final suffix = '$sep${region.$2}';
        if (title.endsWith(suffix)) {
          title = title.substring(0, title.length - suffix.length).trim();
        }
      }
    }
    return title;
  }

  static List<Collection> _stations() => [
    for (final seed in _stationSeeds)
      Collection(
        id: 'station:${seed.$2}',
        title: seed.$1,
        subtitle: 'Station',
        kind: CollectionKind.station,
        query: seed.$2,
      ),
  ];
}

class _Shelf {
  const _Shelf({required this.title, required this.items});
  final String title;
  final List<Map<String, dynamic>> items;
}

class _ChartCache {
  const _ChartCache(this.at, this.songs, this.resolved);

  final DateTime at;
  final List<Song> songs;

  /// How many Billboard rows have already been matched, including the ones that
  /// produced no playable song, so a later call resumes from the right offset.
  final int resolved;
}

class _Header {
  const _Header({
    this.title = '',
    this.meta = '',
    this.artist = '',
    this.image = '',
    this.description = '',
  });

  final String title;
  final String meta;
  final String artist;
  final String image;
  final String description;
}

class SearchResults {
  const SearchResults({
    this.songs = const [],
    this.albums = const [],
    this.artists = const [],
    this.playlists = const [],
    this.podcasts = const [],
  });

  final List<Song> songs;
  final List<Collection> albums;
  final List<Artist> artists;
  final List<Collection> playlists;
  final List<Collection> podcasts;

  bool get isEmpty =>
      songs.isEmpty &&
      albums.isEmpty &&
      artists.isEmpty &&
      playlists.isEmpty &&
      podcasts.isEmpty;
}
