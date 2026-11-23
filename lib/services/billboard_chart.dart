import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// One published position on a Billboard chart.
class BillboardEntry {
  const BillboardEntry({
    required this.rank,
    required this.title,
    required this.artist,
    this.imageUrl,
  });

  final int rank;
  final String title;
  final String artist;
  final String? imageUrl;

  @override
  String toString() => '#$rank $title — $artist';
}

/// Reads Billboard's published charts so the app's chart shelves carry the real
/// listings instead of whatever YouTube regionalises into its own chart
/// playlist.
///
/// The pages are plain server-rendered HTML with no JavaScript and no bot
/// wall, so a desktop user agent plus a row-scoped regular expression is
/// enough. No HTML parser is pulled in to keep the dependency list unchanged.
class BillboardCharts {
  BillboardCharts({http.Client? client, this.ttl = const Duration(minutes: 10)})
    : _client = client ?? http.Client();

  final http.Client _client;
  final Duration ttl;

  final _cache = <String, List<BillboardEntry>>{};
  final _cacheAt = <String, DateTime>{};
  final _inFlight = <String, Future<List<BillboardEntry>>>{};

  static const _agent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  /// Returns the chart in published order, or an empty list when the page
  /// cannot be read. Callers treat an empty result as "fall back".
  ///
  /// Billboard republishes weekly, so entries expire after [ttl]: a long-lived
  /// session must not replay the first listing it ever fetched.
  Future<List<BillboardEntry>> fetch(String slug) async {
    final cached = _cache[slug];
    final at = _cacheAt[slug];
    if (cached != null && at != null && DateTime.now().difference(at) < ttl) {
      return cached;
    }
    final pending = _inFlight[slug];
    if (pending != null) return pending;

    final future = _load(slug);
    _inFlight[slug] = future;
    try {
      final entries = await future;
      if (entries.isNotEmpty) {
        _cache[slug] = entries;
        _cacheAt[slug] = DateTime.now();
      }
      return entries;
    } finally {
      _inFlight.remove(slug);
    }
  }

  Future<List<BillboardEntry>> _load(String slug) async {
    try {
      final res = await _client
          .get(
            Uri.parse('https://www.billboard.com/charts/$slug/'),
            headers: const {'User-Agent': _agent, 'Accept': 'text/html'},
          )
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) return const [];
      return parse(utf8.decode(res.bodyBytes, allowMalformed: true));
    } catch (_) {
      return const [];
    }
  }

  /// Exposed for tests: turns a chart page into rows.
  static List<BillboardEntry> parse(String html) {
    const marker = 'o-chart-results-list-row-container';
    final starts = <int>[];
    var from = 0;
    while (true) {
      final at = html.indexOf(marker, from);
      if (at < 0) break;
      starts.add(at);
      from = at + marker.length;
    }
    if (starts.isEmpty) return const [];

    final entries = <BillboardEntry>[];
    for (var i = 0; i < starts.length; i++) {
      final end = i + 1 < starts.length ? starts[i + 1] : html.length;
      final row = html.substring(starts[i], end);
      final entry = _parseRow(row, entries.length + 1);
      if (entry != null) entries.add(entry);
    }
    return entries;
  }

  static final _rank = RegExp(r'<span class="c-label[^"]*"[^>]*>\s*(\d+)\s*<');
  static final _img = RegExp(r'<img\b[^>]*>', caseSensitive: false);
  static final _lazySrc = RegExp(r'data-lazy-src="([^"]+)"');
  static final _src = RegExp(r'\bsrc="([^"]+)"');
  static final _title = RegExp(r'<h3\b[^>]*>(.*?)</h3>', dotAll: true);
  // The artist span is the one that turns its links black; the chart-statistic
  // spans above it reuse `c-label` but carry no links.
  static final _artist = RegExp(
    r'a-children-link-color-black[^>]*>(.*?)</span>',
    dotAll: true,
  );
  static final _anchor = RegExp(r'<a\b[^>]*>(.*?)</a>', dotAll: true);
  static final _tag = RegExp(r'<[^>]+>');

  static BillboardEntry? _parseRow(String row, int fallbackRank) {
    final titleMatch = _title.firstMatch(row);
    if (titleMatch == null) return null;
    final title = _text(titleMatch.group(1)!);
    if (title.isEmpty) return null;

    final artistMatch = _artist.firstMatch(row);
    if (artistMatch == null) return null;
    final credits = _anchor
        .allMatches(artistMatch.group(1)!)
        .map((m) => _text(m.group(1)!))
        .where((name) => name.isNotEmpty)
        .toList();
    final artist = credits.isEmpty
        ? _text(artistMatch.group(1)!)
        : credits.join(', ');
    if (artist.isEmpty) return null;

    final rankMatch = _rank.firstMatch(row);
    final rank = rankMatch == null
        ? fallbackRank
        : int.parse(rankMatch.group(1)!);

    return BillboardEntry(
      rank: rank,
      title: title,
      artist: artist,
      imageUrl: _image(row),
    );
  }

  static String? _image(String row) {
    final tag = _img.firstMatch(row);
    if (tag == null) return null;
    final raw = tag.group(0)!;
    for (final pattern in [_lazySrc, _src]) {
      final match = pattern.firstMatch(raw);
      if (match == null) continue;
      final url = match.group(1)!.trim();
      if (url.isEmpty || url.contains('lazyload-fallback')) continue;
      if (!url.startsWith('http')) continue;
      return url;
    }
    return null;
  }

  static String _text(String raw) =>
      _decode(raw.replaceAll(_tag, ' ')).replaceAll(RegExp(r'\s+'), ' ').trim();

  static final _entity = RegExp(r'&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z]+);');

  /// Billboard encodes titles, so `Choosin&#039; Texas` has to come back as
  /// `Choosin' Texas` or the search query misses the real track.
  static String _decode(String value) => value.replaceAllMapped(_entity, (m) {
    final body = m.group(1)!;
    if (body.startsWith('#')) {
      final hex = body.length > 1 && (body[1] == 'x' || body[1] == 'X');
      final code = int.tryParse(
        hex ? body.substring(2) : body.substring(1),
        radix: hex ? 16 : 10,
      );
      if (code == null) return m.group(0)!;
      return String.fromCharCode(code);
    }
    switch (body) {
      case 'amp':
        return '&';
      case 'quot':
        return '"';
      case 'apos':
        return "'";
      case 'lt':
        return '<';
      case 'gt':
        return '>';
      case 'nbsp':
        return ' ';
      case 'hellip':
        return '…';
      case 'ndash':
        return '–';
      case 'mdash':
        return '—';
      case 'lsquo':
        return '‘';
      case 'rsquo':
        return '’';
      case 'ldquo':
        return '“';
      case 'rdquo':
        return '”';
      default:
        return m.group(0)!;
    }
  });
}

/// Billboard slugs, keyed by the same market codes the app already uses.
///
/// Only markets with a published Billboard chart appear here; everywhere else
/// keeps the YouTube chart playlist.
const billboardSlugs = <String, String>{
  'GLOBAL': 'billboard-global-200',
  'US': 'hot-100',
  'GB': 'official-uk-songs',
  'JP': 'japan-hot-100',
  'FR': 'france-songs',
  'ID': 'indonesia-songs',
  'PE': 'peru-songs',
  'AU': 'australia-songs',
  'DE': 'germany-songs',
  'ES': 'spain-songs',
  'MX': 'mexico-songs',
  'NL': 'netherlands-songs',
  'HK': 'hong-kong-songs',
  'SE': 'sweden-songs',
  'CH': 'switzerland-songs',
};

String? billboardSlugFor(String market) =>
    billboardSlugs[market.trim().toUpperCase()];
