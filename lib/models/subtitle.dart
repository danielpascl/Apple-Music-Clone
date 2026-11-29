/// One cue from a subtitle track.
///
/// [end] is exclusive-in-spirit but compared inclusively: a cue whose end
/// equals the position still belongs on screen for that frame, which is what
/// every player does and what avoids a one-frame gap between back-to-back cues.
class SubtitleCue {
  const SubtitleCue({
    required this.start,
    required this.end,
    required this.text,
  });

  final Duration start;
  final Duration end;
  final String text;

  bool covers(Duration position) => position >= start && position <= end;

  @override
  String toString() => '[${start.inMilliseconds}-${end.inMilliseconds}] $text';
}

/// A parsed subtitle file.
///
/// Only two formats matter in practice for a YouTube Music client: SRT and
/// WebVTT. YouTube's own timed-text endpoint answers WebVTT, and hand-made
/// files people import are almost always SRT. TTML/ASS are deliberately not
/// parsed — they carry styling the Apple Music look would have to throw away
/// anyway.
class SubtitleTrack {
  const SubtitleTrack({required this.cues, this.label = ''});

  /// Sorted by start time, with zero-length and invalid cues already removed.
  final List<SubtitleCue> cues;

  /// Shown in the picker, e.g. `English` or a file name.
  final String label;

  bool get isEmpty => cues.isEmpty;

  /// The cue covering [position], or null between cues.
  ///
  /// Binary search: a film has hundreds of cues and this runs every frame
  /// while the subtitle overlay is open.
  SubtitleCue? cueAt(Duration position) {
    var low = 0;
    var high = cues.length - 1;
    while (low <= high) {
      final mid = low + ((high - low) >> 1);
      final cue = cues[mid];
      if (position < cue.start) {
        high = mid - 1;
      } else if (position > cue.end) {
        low = mid + 1;
      } else {
        return cue;
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Parsing
  // ---------------------------------------------------------------------------

  /// Parses [source], detecting the format by its content rather than by the
  /// file extension: plenty of `.txt` files are really SRT, and a WebVTT file
  /// saved with the wrong extension still says `WEBVTT` on its first line.
  static SubtitleTrack parse(String source, {String label = ''}) {
    final text = source.replaceFirst('\uFEFF', '');
    final isVtt = text.trimLeft().toUpperCase().startsWith('WEBVTT');
    final cues = isVtt ? _parseVtt(text) : _parseSrt(text);
    cues.sort((a, b) => a.start.compareTo(b.start));
    return SubtitleTrack(cues: cues, label: label);
  }

  static List<SubtitleCue> _parseSrt(String source) {
    final cues = <SubtitleCue>[];
    for (final block in _blocks(source)) {
      final lines = block.split('\n');
      // An SRT block starts with an ordinal, which some writers omit.
      final index = (lines.length > 1 && _timestampLine(lines.first) == null)
          ? 1
          : 0;
      final timing = _timestampLine(lines[index]);
      if (timing == null) continue;
      final body = lines.skip(index + 1).join('\n').trim();
      final cue = _cue(timing, body);
      if (cue != null) cues.add(cue);
    }
    return cues;
  }

  static List<SubtitleCue> _parseVtt(String source) {
    final cues = <SubtitleCue>[];
    for (final block in _blocks(source)) {
      final lines = block
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .toList();
      if (lines.isEmpty) continue;
      // `WEBVTT`, `NOTE ...` and `STYLE` blocks carry no cues.
      if (lines.first.startsWith('WEBVTT') || lines.first.startsWith('NOTE')) {
        continue;
      }
      var index = 0;
      if (lines.length > 1 && _timestampLine(lines[0]) == null) index = 1;
      final timing = _timestampLine(lines[index]);
      if (timing == null) continue;
      final body = lines.skip(index + 1).join('\n').trim();
      final cue = _cue(timing, body);
      if (cue != null) cues.add(cue);
    }
    return cues;
  }

  /// Splits on blank lines. Blank lines inside a cue would break this, but both
  /// formats forbid them; a cue that needs a gap uses `&#10;` or two lines.
  static Iterable<String> _blocks(String source) sync* {
    final buffer = StringBuffer();
    for (final line in source.split('\n')) {
      if (line.trim().isEmpty) {
        final block = buffer.toString().trim();
        if (block.isNotEmpty) yield block;
        buffer.clear();
      } else {
        if (buffer.isNotEmpty) buffer.write('\n');
        buffer.write(line.replaceAll('\r', ''));
      }
    }
    final tail = buffer.toString().trim();
    if (tail.isNotEmpty) yield tail;
  }

  /// `00:01:02,500 --> 00:01:05,000` (SRT) or `00:01.000 --> 00:03.000` (VTT,
  /// where the hours are optional). Cue settings after the end timestamp are
  /// ignored.
  static ({Duration start, Duration end})? _timestampLine(String line) {
    final arrow = line.indexOf('-->');
    if (arrow < 0) return null;
    final left = line.substring(0, arrow).trim();
    final right = line.substring(arrow + 3).trim().split(' ').first;
    final start = _timestamp(left);
    final end = _timestamp(right);
    if (start == null || end == null) return null;
    return (start: start, end: end);
  }

  static Duration? _timestamp(String value) {
    final parts = value.replaceAll(',', '.').split(':');
    if (parts.length < 2 || parts.length > 3) return null;
    final seconds = double.tryParse(parts.last);
    if (seconds == null) return null;
    final minutes = int.tryParse(parts[parts.length - 2]);
    if (minutes == null) return null;
    final hours = parts.length == 3 ? int.tryParse(parts.first) : 0;
    if (hours == null) return null;
    final milliseconds = (seconds * 1000).round();
    return Duration(hours: hours, minutes: minutes, milliseconds: milliseconds);
  }

  static SubtitleCue? _cue(
    ({Duration start, Duration end}) timing,
    String raw,
  ) {
    // Inline markup is what makes subtitles look wrong: `<i>`, `{\an8}` and
    // WebVTT's `<c.color>` tags would all render as literal text.
    final text = clean(raw);
    if (text.isEmpty || timing.end <= timing.start) return null;
    return SubtitleCue(start: timing.start, end: timing.end, text: text);
  }

  /// Strips every tag either format allows, unescapes the entities they use,
  /// and joins wrapped lines with a space so a two-line cue reads as one
  /// sentence on a phone screen.
  static String clean(String raw) {
    var text = raw
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll(RegExp(r'\{\\[^}]*\}'), '')
        .replaceAll(RegExp(r'&nbsp;', caseSensitive: false), ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&#10;', ' ');
    return text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .join(' ')
        .trim();
  }
}
