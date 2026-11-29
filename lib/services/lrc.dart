import '../models/lyrics.dart';

/// Parses LRC timing data into [LyricLine]s.
///
/// Two dialects are in the wild and both are handled here:
///
/// * plain LRC — `[mm:ss.xx] a line of words`
/// * enhanced LRC — `[mm:ss.xx] <mm:ss.xx>word <mm:ss.xx>word`, where each word
///   carries its own timestamp. That is what the karaoke fill needs.
///
/// The parser is deliberately forgiving: timestamps may use `.` or `:` before
/// the fraction, the fraction may be 1–3 digits, a line may repeat several
/// timestamps (a chorus), and unknown `[key:value]` tags are ignored except for
/// `[offset:±ms]`, which every LRC consumer is expected to honour.
class Lrc {
  const Lrc._();

  static final _stamp = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
  static final _wordStamp = RegExp(r'<(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>');
  static final _offsetTag = RegExp(
    r'\[offset:\s*([+-]?\d+)\s*\]',
    caseSensitive: false,
  );

  /// `true` when [text] carries at least one usable timestamp.
  static bool looksTimed(String text) => _stamp.hasMatch(text);

  /// Time per fraction digit: 1 → 100 ms, 2 → 10 ms, 3 → 1 ms.
  static int _fractionMs(String? digits) {
    if (digits == null || digits.isEmpty) return 0;
    final value = int.tryParse(digits) ?? 0;
    return switch (digits.length) {
      1 => value * 100,
      2 => value * 10,
      _ => value,
    };
  }

  static Duration _timeOf(Match match) => Duration(
    minutes: int.tryParse(match.group(1) ?? '') ?? 0,
    seconds: int.tryParse(match.group(2) ?? '') ?? 0,
    milliseconds: _fractionMs(match.group(3)),
  );

  /// Parses [raw] into ordered, non-overlapping lines.
  ///
  /// [duration] is used only to close the final line; when it is missing the
  /// last line is given a generous four seconds, which is enough for the
  /// highlighter to hand over to the end-of-track state.
  static List<LyricLine> parse(String raw, {Duration? duration}) {
    if (raw.trim().isEmpty) return const [];

    final offsetMatch = _offsetTag.firstMatch(raw);
    final offset = Duration(
      milliseconds: int.tryParse(offsetMatch?.group(1) ?? '') ?? 0,
    );

    // A chorus repeats one line under several timestamps, so the raw entries
    // are collected first and sorted afterwards.
    final entries = <({Duration at, String content})>[];
    for (final source in raw.replaceAll('\r\n', '\n').split('\n')) {
      final line = source.trimRight();
      if (line.isEmpty) continue;

      final stamps = <Duration>[];
      var cursor = 0;
      while (cursor < line.length) {
        final match = _stamp.matchAsPrefix(line, cursor);
        if (match == null) break;
        stamps.add(_timeOf(match) + offset);
        cursor = match.end;
      }
      // Metadata lines (`[ti:…]`) and prose without timestamps land here.
      if (stamps.isEmpty) continue;

      final content = line.substring(cursor);
      for (final at in stamps) {
        entries.add((at: at, content: content));
      }
    }
    if (entries.isEmpty) return const [];

    entries.sort((a, b) => a.at.compareTo(b.at));

    final lines = <LyricLine>[];
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      if (entry.at < Duration.zero) continue;
      final next = i + 1 < entries.length ? entries[i + 1].at : null;
      final end =
          next ??
          (duration != null && duration > entry.at
              ? duration
              : entry.at + const Duration(seconds: 4));
      // Two identical timestamps mean one of them is junk; the first wins so
      // the line is not drawn twice in the same instant.
      if (lines.isNotEmpty && lines.last.start == entry.at) continue;

      final words = _wordsIn(entry.content, end);
      lines.add(
        LyricLine(
          start: entry.at,
          end: end,
          text: _stripWordTags(entry.content).trim(),
          words: words,
        ),
      );
    }
    return lines;
  }

  static final _anyTag = RegExp(r'<[^>]*>');

  static String _stripWordTags(String content) =>
      content.replaceAll(_wordStamp, '').replaceAll(_anyTag, '');

  /// Splits an enhanced-LRC line into timed words.
  ///
  /// The text between two tags belongs to the earlier tag, which matches how
  /// editors write enhanced LRC (the trailing space included so wrapping still
  /// looks natural).
  static List<LyricWord> _wordsIn(String content, Duration lineEnd) {
    final matches = _wordStamp.allMatches(content).toList();
    if (matches.length < 2) return const [];

    final words = <LyricWord>[];
    for (var i = 0; i < matches.length; i++) {
      final match = matches[i];
      final start = _timeOf(match);
      final stop = i + 1 < matches.length ? _timeOf(matches[i + 1]) : lineEnd;
      final text = content
          .substring(
            match.end,
            i + 1 < matches.length ? matches[i + 1].start : content.length,
          )
          .replaceAll(_anyTag, '');
      if (text.trim().isEmpty) continue;
      words.add(
        LyricWord(
          start: start,
          // A malformed file can put the next word before this one; clamping
          // keeps the highlighter monotonic instead of flickering.
          end: stop > start ? stop : start + const Duration(milliseconds: 300),
          text: text,
        ),
      );
    }
    return words;
  }

  /// Index of the line being sung at [position], or the last line that has
  /// already started when the position falls in a gap.
  ///
  /// Returns `-1` before the first line begins, so the UI can show a "starts
  /// in a moment" state instead of highlighting line one early.
  static int activeIndex(List<LyricLine> lines, Duration position) {
    if (lines.isEmpty) return -1;
    var low = 0;
    var high = lines.length - 1;
    var found = -1;
    while (low <= high) {
      final mid = (low + high) ~/ 2;
      if (lines[mid].start <= position) {
        found = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return found;
  }

  /// How much of [line] has been sung at [position], clamped to 0–1.
  ///
  /// Word-synced lines are measured word by word so the fill does not race
  /// ahead of a slow phrase; plain lines fall back to a linear sweep.
  static double fillOf(LyricLine line, Duration position) {
    final span = line.end - line.start;
    if (span <= Duration.zero) return position >= line.end ? 1 : 0;

    if (line.words.isEmpty) {
      final elapsed = position - line.start;
      return (elapsed.inMilliseconds / span.inMilliseconds).clamp(0.0, 1.0);
    }

    // Weight each word by how long it is held, then add the partial credit for
    // the word currently being sung.
    final total = line.words.fold<int>(
      0,
      (sum, word) => sum + (word.end - word.start).inMilliseconds,
    );
    if (total <= 0) return 0;

    var done = 0;
    for (final word in line.words) {
      if (position >= word.end) {
        done += (word.end - word.start).inMilliseconds;
        continue;
      }
      if (position <= word.start) break;
      done += (position - word.start).inMilliseconds;
      break;
    }
    return (done / total).clamp(0.0, 1.0);
  }
}
