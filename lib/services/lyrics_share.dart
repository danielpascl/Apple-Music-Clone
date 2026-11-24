/// Which lines of a song may appear on one share card.
///
/// Spotify and YouTube Music both cap the card so the words still read as a
/// verse rather than a wall of text, and both require the lines to be
/// consecutive: three lines lifted from three different verses read as a broken
/// sentence.
class LyricsShareSelection {
  LyricsShareSelection({int? initial})
    : _first = initial,
      _last = initial;

  /// Most lines a single card may carry.
  static const maxLines = 3;

  int? _first;
  int? _last;

  /// Lowest selected index, or null when nothing is picked.
  int? get first => _first;

  /// Highest selected index, or null when nothing is picked.
  int? get last => _last;

  bool get isEmpty => _first == null;

  int get count => isEmpty ? 0 : _last! - _first! + 1;

  bool contains(int index) =>
      !isEmpty && index >= _first! && index <= _last!;

  /// Applies a tap on [index].
  ///
  /// [onLimitReached] fires only when the tap would have extended an already
  /// full selection — the one case where nothing visibly happens, so the sheet
  /// has to say why.
  void toggle(int index, {void Function()? onLimitReached}) {
    final first = _first;
    if (first == null) {
      _first = index;
      _last = index;
      return;
    }
    final last = _last!;

    if (index == first && index == last) {
      _first = null;
      _last = null;
    } else if (index == first) {
      _first = first + 1;
    } else if (index == last) {
      _last = last - 1;
    } else if (index > first && index < last) {
      // A tap inside a longer pick is ambiguous — which end was meant? Starting
      // again from that line is the reading with no hidden rule behind it.
      _first = index;
      _last = index;
    } else if (index == first - 1 || index == last + 1) {
      if (count >= maxLines) {
        onLimitReached?.call();
        return;
      }
      if (index < first) {
        _first = index;
      } else {
        _last = index;
      }
    } else {
      _first = index;
      _last = index;
    }
  }

  /// The picked lines in order, blank separators dropped: a pick that grew
  /// across a verse break skips the gap rather than printing an empty row.
  List<String> linesOf(List<String> lines) {
    final first = _first;
    if (first == null) return const [];
    return [
      for (var i = first; i <= _last!; i++)
        if (i >= 0 && i < lines.length && lines[i].trim().isNotEmpty)
          lines[i].trim(),
    ];
  }
}
