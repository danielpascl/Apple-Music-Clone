import 'hanzi_tables.dart';

/// Which hanzi script a piece of text is written in.
enum HanziScript { none, simplified, traditional }

/// Traditional/Simplified conversion backed by the bundled OpenCC tables, so it
/// works offline and needs no native dependency.
abstract final class Hanzi {
  /// Longest phrase key, used to bound the greedy scan.
  static const int _maxPhrase = 14;

  /// Traditional-only characters, i.e. ones the simplified table never sees as
  /// input. The two key sets barely overlap, so counting hits is enough to tell
  /// which script a line is written in.
  static final Set<int> _traditionalOnly = _exclusive(
    hanziT2sKeys,
    hanziS2tKeys,
  );

  /// Simplified-only characters.
  static final Set<int> _simplifiedOnly = _exclusive(
    hanziS2tKeys,
    hanziT2sKeys,
  );

  /// Script [text] leans towards, or [HanziScript.none] when it is not Chinese,
  /// the markers tie, or there are none.
  static HanziScript detect(String text) {
    var traditional = 0;
    var simplified = 0;
    for (final rune in text.runes) {
      if (_traditionalOnly.contains(rune)) {
        traditional++;
      } else if (_simplifiedOnly.contains(rune)) {
        simplified++;
      }
    }
    if (traditional == simplified) return HanziScript.none;
    return traditional > simplified
        ? HanziScript.traditional
        : HanziScript.simplified;
  }

  /// Converts towards [script], leaving [HanziScript.none] untouched.
  static String to(String text, HanziScript script) => switch (script) {
    HanziScript.traditional => toTraditional(text),
    HanziScript.simplified => toSimplified(text),
    HanziScript.none => text,
  };

  /// Rewrites [text] only when it is written in the opposite script.
  static String match(String text, HanziScript script) {
    if (script == HanziScript.none || text.isEmpty) return text;
    return detect(text) == script ? text : to(text, script);
  }

  /// True when [text] is Chinese rather than Japanese or Korean, which also use
  /// han characters but must not be rewritten.
  static bool isChinese(String text) {
    var han = 0;
    for (final rune in text.runes) {
      if ((rune >= 0x3040 && rune <= 0x30FF) ||
          (rune >= 0xAC00 && rune <= 0xD7AF)) {
        return false;
      }
      if (rune >= 0x3400 && rune <= 0x9FFF) han++;
    }
    return han > 0;
  }

  /// The script the listener asked for, or the one their market reads when the
  /// preference is automatic. Taiwan, Hong Kong and Macau read Traditional.
  static HanziScript targetFor({
    required String preference,
    String region = '',
  }) {
    return switch (preference) {
      'simplified' => HanziScript.simplified,
      'traditional' => HanziScript.traditional,
      _ =>
        _traditionalMarkets.contains(region.toUpperCase())
            ? HanziScript.traditional
            : HanziScript.simplified,
    };
  }

  static String toSimplified(String text) => _convert(text, _t2s, _phrases);

  static String toTraditional(String text) => _convert(text, _s2t, _noPhrases);

  /// Replaces characters one at a time, with a greedy longest-match phrase scan
  /// first so idioms with an irregular conversion (一目瞭然) stay correct.
  static String _convert(
    String text,
    Map<int, int> single,
    Map<String, String> phrases,
  ) {
    if (text.isEmpty) return text;
    final out = StringBuffer();
    var i = 0;
    while (i < text.length) {
      final keyLength = _phraseLengthAt(text, i);
      if (keyLength > 0) {
        final key = text.substring(i, i + keyLength);
        final hit = phrases[key];
        if (hit != null) {
          out.write(hit);
          i += keyLength;
          continue;
        }
      }
      final unit = text.codeUnitAt(i);
      out.writeCharCode(single[unit] ?? unit);
      i++;
    }
    return out.toString();
  }

  static int _phraseLengthAt(String text, int start) {
    if (_phrases.isEmpty) return 0;
    var best = 0;
    var end = start + _maxPhrase;
    if (end > text.length) end = text.length;
    for (var stop = start + 2; stop <= end; stop++) {
      if (_phrases.containsKey(text.substring(start, stop))) {
        best = stop - start;
      }
    }
    return best;
  }

  static const _traditionalMarkets = {'TW', 'HK', 'MO'};
  static const Map<String, String> _noPhrases = {};

  static final Map<int, int> _t2s = _index(hanziT2sKeys, hanziT2sValues);
  static final Map<int, int> _s2t = _index(hanziS2tKeys, hanziS2tValues);

  static final Map<String, String> _phrases = {
    for (final row in hanziT2sPhrases.split('\n'))
      if (row.contains('\t'))
        row.substring(0, row.indexOf('\t')): row.substring(
          row.indexOf('\t') + 1,
        ),
  };

  static Map<int, int> _index(String keys, String values) {
    final map = <int, int>{};
    for (var i = 0; i < keys.length && i < values.length; i++) {
      map[keys.codeUnitAt(i)] = values.codeUnitAt(i);
    }
    return map;
  }

  static Set<int> _exclusive(String keys, String other) => {
    for (final unit in keys.codeUnits)
      if (!other.contains(String.fromCharCode(unit))) unit,
  };
}
