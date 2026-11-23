/// Words for one track, together with whoever supplied them.
class Lyrics {
  const Lyrics({required this.text, this.attribution = ''});

  final String text;

  /// Where the words came from, e.g. `Sumber: LyricFind`.
  final String attribution;

  bool get isEmpty => text.trim().isEmpty;

  /// The text split into displayable lines.
  List<String> get lines =>
      text.split('\n').map((line) => line.trimRight()).toList();
}
