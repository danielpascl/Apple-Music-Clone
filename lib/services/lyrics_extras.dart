import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/lyrics.dart';

/// Translation and romanisation for one set of lyrics, indexed by line.
///
/// Both lists are the same length as the lines they were built from, with
/// `null` where a line has nothing to add: a blank gap, an instrumental marker,
/// or a line that is already in the language the listener reads.
class LyricsExtras {
  const LyricsExtras({
    this.translated = const [],
    this.romanized = const [],
    this.language = '',
  });

  /// Lines rewritten into the listener's language.
  final List<String?> translated;

  /// Lines spelled out in Latin letters, e.g. pinyin or romaji.
  final List<String?> romanized;

  /// Language the lines were detected in, empty when the service declined.
  final String language;

  bool get isEmpty => !translated.any(_has) && !romanized.any(_has);

  String? translatedAt(int index) =>
      index >= 0 && index < translated.length ? translated[index] : null;

  String? romanizedAt(int index) =>
      index >= 0 && index < romanized.length ? romanized[index] : null;

  static bool _has(String? value) => value != null && value.trim().isNotEmpty;
}

/// Fills in translations and romanisation using Google's public translate
/// endpoint.
///
/// The endpoint takes no key, which matters: Aria ships without credentials and
/// must keep working after a fresh checkout. It answers both requests at once —
/// `dt=t` for the translation, `dt=rm` for a transliteration of the source — so
/// a line costs a single round trip rather than two.
///
/// Lines are sent together, joined by a sentinel. Batching is not just about
/// speed: the endpoint has a per-request length limit, and one request per line
/// for a four-minute song is sixty round trips. The newline cannot be the
/// separator because the transliteration collapses newlines into a single
/// space-joined string, so a fullwidth pipe is used instead — it survives in
/// both answers and is rare enough in lyrics to be safe.
///
/// Nothing here throws. A song without a network gets no extras, which is the
/// same state as a song the service has nothing to say about.
class LyricsTranslator {
  LyricsTranslator({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  final _cache = <String, ({DateTime at, LyricsExtras extras})>{};

  static const _endpoint =
      'https://translate.googleapis.com/translate_a/single';
  static const _timeout = Duration(seconds: 10);

  /// Lines per request. Twelve keeps the payload well under the limit while
  /// still turning a long song into a handful of calls.
  static const _chunk = 12;

  static const _ttl = Duration(hours: 6);
  static const _limit = 80;

  /// Separator that survives both the translation and the transliteration.
  static final _separator = RegExp(r'[｜|]');

  /// Fetches extras for [lines], reusing a recent answer for the same track.
  ///
  /// [target] is a language code from the app's own list; an empty string or a
  /// code equal to the detected language turns translation off, and
  /// [romanize] is skipped for languages that are already written in Latin.
  Future<LyricsExtras> extrasFor(
    List<LyricLine> lines, {
    required String target,
    required bool romanize,
    String cacheKey = '',
  }) async {
    if (lines.isEmpty || (target.isEmpty && !romanize)) {
      return const LyricsExtras();
    }

    final key = '$cacheKey|$target|$romanize';
    final hit = _cache[key];
    if (hit != null && DateTime.now().difference(hit.at) < _ttl) {
      return hit.extras;
    }

    final extras = await _build(lines, target, romanize);
    if (!extras.isEmpty) _remember(key, extras);
    return extras;
  }

  Future<LyricsExtras> _build(
    List<LyricLine> lines,
    String target,
    bool romanize,
  ) async {
    final translated = List<String?>.filled(lines.length, null);
    final romanized = List<String?>.filled(lines.length, null);

    // Only lines with something to say are sent; everything else keeps its
    // null and is simply not drawn.
    final indices = <int>[
      for (var i = 0; i < lines.length; i++)
        if (_speaks(lines[i].text)) i,
    ];
    if (indices.isEmpty) return const LyricsExtras();

    var language = '';
    for (var start = 0; start < indices.length; start += _chunk) {
      final slice = indices.sublist(
        start,
        (start + _chunk).clamp(0, indices.length),
      );
      final detected = await _fill(
        slice,
        lines,
        translated,
        romanized,
        target,
        romanize,
      );
      if (detected.isNotEmpty) language = detected;
    }

    return LyricsExtras(
      translated: translated,
      romanized: romanized,
      language: language,
    );
  }

  /// Translates [indices] in one request, splitting the work in half when the
  /// answer does not line up.
  ///
  /// A count mismatch means a line contained the separator itself, or the
  /// endpoint merged two lines it thought were one sentence. Halving repeats
  /// the request on smaller batches and bottoms out at a single line, so the
  /// damage from one bad line stays confined to that line instead of throwing
  /// the whole song's alignment off by one.
  Future<String> _fill(
    List<int> indices,
    List<LyricLine> lines,
    List<String?> translated,
    List<String?> romanized,
    String target,
    bool romanize,
  ) async {
    if (indices.isEmpty) return '';

    final texts = [for (final i in indices) _sanitize(lines[i].text)];
    final answer = await _request(texts, target);
    if (answer != null && answer.fits(indices.length)) {
      for (var k = 0; k < indices.length; k++) {
        final original = lines[indices[k]].text;
        if (target.isNotEmpty) {
          translated[indices[k]] = _worth(answer.trans[k], original);
        }
        if (romanize && answer.roman.length == indices.length) {
          romanized[indices[k]] = _worth(answer.roman[k], original);
        }
      }
      return answer.language;
    }

    if (indices.length == 1) return '';
    final mid = indices.length ~/ 2;
    final first = await _fill(
      indices.sublist(0, mid),
      lines,
      translated,
      romanized,
      target,
      romanize,
    );
    final second = await _fill(
      indices.sublist(mid),
      lines,
      translated,
      romanized,
      target,
      romanize,
    );
    return first.isNotEmpty ? first : second;
  }

  Future<_Answer?> _request(List<String> texts, String target) async {
    final query = texts.join(' ｜ ');
    // Built as a string rather than a map: the query needs two `dt` values and
    // a map literal cannot hold the same key twice.
    final body = Uri(
      queryParameters: {
        'client': 'gtx',
        'sl': 'auto',
        'dj': '1',
        // `tl` is mandatory: without it the endpoint answers with no sentence
        // data at all, not even the transliteration. When only romanisation was
        // asked for, English stands in and its translation is discarded.
        'tl': _targetCode(target.isEmpty ? 'en' : target),
        'dt': 't',
        'q': query,
      },
    ).query;

    try {
      final res = await _client
          .post(
            Uri.parse(_endpoint),
            headers: const {
              'Content-Type':
                  'application/x-www-form-urlencoded; charset=UTF-8',
            },
            body: '$body&dt=rm',
          )
          .timeout(_timeout);
      if (res.statusCode != 200) return null;

      final raw = jsonDecode(utf8.decode(res.bodyBytes));
      if (raw is! Map) return null;

      final sentences = raw['sentences'];
      if (sentences is! List) return null;

      // The endpoint splits a request at sentence punctuation, so a batch of
      // lines comes back as many segments. They are concatenated in order
      // before splitting, which restores the original line count no matter
      // where the boundaries fell.
      final joined = StringBuffer();
      var roman = '';
      for (final sentence in sentences) {
        if (sentence is! Map) continue;
        final trans = sentence['trans'];
        if (trans is String) joined.write(trans);
        final translit = sentence['src_translit'];
        if (translit is String && translit.trim().isNotEmpty) {
          roman = translit;
        }
      }

      final language = raw['src'];
      return _Answer(
        trans: _split(joined.toString()),
        roman: _split(roman),
        language: language is String ? language : '',
      );
    } catch (_) {
      return null;
    }
  }

  static List<String> _split(String value) {
    if (value.trim().isEmpty) return const [];
    return value.split(_separator);
  }

  /// `tl` values the endpoint knows that differ from the app's own codes.
  static String _targetCode(String code) => switch (code) {
    'zh' => 'zh-CN',
    'pt' => 'pt-BR',
    _ => code,
  };

  /// Strips markers the endpoint would otherwise try to translate, and any
  /// separator the line already contained.
  static String _sanitize(String text) => text
      .replaceAll(_separator, ' ')
      .replaceAll(RegExp(r'[\u266A\u266B]'), ' ')
      .trim();

  /// Whether a line has words worth sending. Instrumental markers and blank
  /// spacer lines would come back as noise and push the alignment off.
  static bool _speaks(String text) {
    for (final rune in text.runes) {
      if (rune == 0x266A || rune == 0x266B) continue;
      if (rune >= 0x30 && rune <= 0x39) return true;
      if (rune >= 0x41 && rune <= 0x5A) return true;
      if (rune >= 0x61 && rune <= 0x7A) return true;
      if (rune >= 0xC0) return true;
    }
    return false;
  }

  /// Drops an answer that only restates the line it came from — a translation
  /// into the song's own language, or a "romanisation" of Latin text.
  static String? _worth(String? value, String original) {
    if (value == null) return null;
    final text = value.trim();
    if (text.isEmpty) return null;
    if (_bare(text) == _bare(original)) return null;
    return text;
  }

  static final _noise = RegExp(r'[\s\p{P}]', unicode: true);

  static String _bare(String value) =>
      value.toLowerCase().replaceAll(_noise, '');

  void _remember(String key, LyricsExtras extras) {
    if (_cache.length >= _limit) {
      _cache.removeWhere((_, e) => DateTime.now().difference(e.at) > _ttl);
      if (_cache.length >= _limit) _cache.clear();
    }
    _cache[key] = (at: DateTime.now(), extras: extras);
  }

  /// Drops every cached answer; used by tests and when the language changes.
  void clear() => _cache.clear();
}

/// One decoded response, before it is matched back to lines.
class _Answer {
  const _Answer({
    required this.trans,
    required this.roman,
    required this.language,
  });

  final List<String> trans;
  final List<String> roman;
  final String language;

  /// True when the answer can be handed back line by line. A source already in
  /// the target language yields no transliteration at all, which is fine: the
  /// lines simply go without one.
  bool fits(int count) {
    if (trans.length != count) return false;
    if (roman.isEmpty) return true;
    return roman.length == count;
  }
}
