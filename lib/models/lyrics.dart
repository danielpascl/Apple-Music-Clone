/// Where a set of words came from.
///
/// The provider is part of the model rather than a detail of the screen so the
/// UI can tell the listener which source to blame for a bad match, and tests
/// can assert the fallback chain ran in the right order.
enum LyricsSource {
  youTubeMusic('YouTube Music'),
  lrcLib('LRCLIB');

  const LyricsSource(this.label);

  /// Short provider name, shown next to the attribution.
  final String label;
}

/// One timed word inside a line.
///
/// Only enhanced LRC carries these; plain synced lyrics time whole lines and
/// leave [LyricLine.words] empty.
class LyricWord {
  const LyricWord({required this.start, required this.end, required this.text});

  final Duration start;
  final Duration end;
  final String text;
}

/// A single line of words with the span it is sung across.
class LyricLine {
  const LyricLine({
    required this.start,
    required this.end,
    required this.text,
    this.words = const [],
  });

  final Duration start;

  /// When the line stops being the active one. Derived from the next line's
  /// start (or the track length for the last line) so the highlighter never
  /// has to guess.
  final Duration end;

  final String text;

  /// Word-level timings, empty for line-synced lyrics.
  final List<LyricWord> words;

  bool get hasWordSync => words.isNotEmpty;

  bool get isBlank => text.trim().isEmpty;

  LyricLine copyWith({String? text}) => LyricLine(
    start: start,
    end: end,
    text: text ?? this.text,
    words: words,
  );
}

/// Words for one track, together with whoever supplied them.
///
/// [text] and [lines] are the plain-text view and stay populated for every
/// source, so a screen that cannot use timing still has something to show.
/// [timedLines] is empty when nothing time-aligned was found, which is exactly
/// the distinction the player UI keys off.
class Lyrics {
  const Lyrics({
    required this.text,
    this.attribution = '',
    this.timedLines = const [],
    this.source = LyricsSource.youTubeMusic,
  });

  final String text;

  /// Where the words came from, e.g. `Sumber: LyricFind`.
  final String attribution;

  /// Time-aligned lines, empty when the words are plain text only.
  final List<LyricLine> timedLines;

  final LyricsSource source;

  bool get isEmpty => text.trim().isEmpty;

  bool get hasTiming => timedLines.isNotEmpty;

  bool get hasWordSync => timedLines.any((line) => line.hasWordSync);

  /// The text split into displayable lines.
  List<String> get lines =>
      text.split('\n').map((line) => line.trimRight()).toList();

  /// Builds the plain-text view of a timed set of lines, skipping the blank
  /// spacer lines that synced files use for instrumental breaks.
  static String plainOf(List<LyricLine> timed) => timed
      .map((line) => line.text.trim())
      .where((line) => line.isNotEmpty)
      .join('\n');
}
