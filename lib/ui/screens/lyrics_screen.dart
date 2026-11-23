import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/lyrics.dart';
import '../../models/song.dart';
import '../../services/app_settings.dart';
import '../../services/hanzi.dart';
import '../../services/yt_music_api.dart';
import '../apple_theme.dart';
import '../nav.dart';

/// Shows the words for the track that was playing when it was opened.
///
/// The fetch is deliberately forgiving: a song can lose its lyrics at any
/// time, and an error page for a feature the listener only poked at would be
/// worse than an empty one.
class LyricsScreen extends StatefulWidget {
  const LyricsScreen({super.key, required this.song});

  final Song song;

  /// Cross-fades into the words instead of sliding an opaque page over the
  /// player. Both screens already blur the same artwork, so a fade reads as one
  /// continuous surface rather than a coloured card arriving from the right.
  static Route<void> route(Song song) => PageRouteBuilder<void>(
    settings: const RouteSettings(name: 'lyrics'),
    opaque: false,
    barrierColor: null,
    transitionDuration: const Duration(milliseconds: 320),
    reverseTransitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (_, __, ___) => LyricsScreen(song: song),
    transitionsBuilder: (_, animation, __, child) => FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
      child: child,
    ),
  );

  @override
  State<LyricsScreen> createState() => _LyricsScreenState();
}

class _LyricsScreenState extends State<LyricsScreen> {
  Lyrics? _lyrics;
  bool _loading = true;

  /// Cache for the converted lines so scrolling does not re-runs the tables.
  String _linesKey = '';
  List<String> _lines = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  /// Lyrics arrive in whichever script the catalogue uses, usually Traditional
  /// for Mandopop, so they are rewritten to match what the listener reads. The
  /// raw text stays untouched in the cache; only the display copy changes.
  List<String> _displayLines(AppSettings settings) {
    final lyrics = _lyrics;
    if (lyrics == null) return const [];
    final raw = lyrics.lines;
    final key = '${settings.lyricsScript}|${settings.region}|${lyrics.text}';
    if (key == _linesKey) return _lines;

    var lines = raw;
    if (raw.isNotEmpty && Hanzi.isChinese(lyrics.text)) {
      final target = Hanzi.targetFor(
        preference: settings.lyricsScript,
        region: settings.region,
      );
      final source = Hanzi.detect(lyrics.text);
      if (source != HanziScript.none && source != target) {
        lines = [for (final line in raw) Hanzi.to(line, target)];
      }
    }

    _linesKey = key;
    _lines = lines;
    return _lines;
  }

  Future<void> _load() async {
    final api = context.read<YtMusicApi>();
    try {
      final lyrics = await api.getLyrics(widget.song.id);
      if (!mounted) return;
      setState(() {
        _lyrics = lyrics;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _lyrics = null;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.song;
    final lyrics = _lyrics;
    final settings = context.watch<AppSettings>();
    final lines = _displayLines(settings);
    return CupertinoPageScaffold(
      backgroundColor: AppleColors.backgroundOf(context),
      child: ArtworkBackdrop(
        imageUrl: song.imageUrl,
        blurSigma: 60,
        opacity: 0.94,
        child: CustomScrollView(
          slivers: [
            CupertinoSliverNavigationBar(
              largeTitle: const Text('Lyrics'),
              backgroundColor: AppleColors.backgroundOf(
                context,
              ).withValues(alpha: 0.72),
              border: null,
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppleText.title3(context),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppleText.subhead(
                        context,
                      ).copyWith(color: AppleColors.secondaryLabelOf(context)),
                    ),
                  ],
                ),
              ),
            ),
            if (_loading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CupertinoActivityIndicator(radius: 13)),
              )
            else if (lyrics == null || lyrics.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: StateMessage(
                  icon: CupertinoIcons.quote_bubble,
                  title: 'No lyrics',
                  message: 'YouTube Music has no words for this track.',
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(24, 26, 24, 44),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate((context, index) {
                    if (index == lines.length) {
                      return _Attribution(text: lyrics.attribution);
                    }
                    final line = lines[index];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Text(
                        line,
                        style: AppleText.title3(context).copyWith(
                          height: 1.35,
                          fontWeight: FontWeight.w600,
                          color: AppleColors.labelOf(context),
                        ),
                      ),
                    );
                  }, childCount: lines.length + 1),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Attribution extends StatelessWidget {
  const _Attribution({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final label = text.isEmpty ? 'Lyrics from YouTube Music' : text;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        label,
        style: AppleText.caption(
          context,
        ).copyWith(color: AppleColors.tertiaryLabelOf(context)),
      ),
    );
  }
}
