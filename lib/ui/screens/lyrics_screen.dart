import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../models/lyrics.dart';
import '../../models/song.dart';
import '../../services/app_settings.dart';
import '../../services/hanzi.dart';
import '../../services/lrc.dart';
import '../../services/lyrics_resolver.dart';
import '../../services/player_controller.dart';
import '../../services/yt_music_api.dart';
import '../apple_theme.dart';
import '../nav.dart';

/// Height of one karaoke row. Fixed on purpose: the list scrolls itself to the
/// line being sung, and a known row height makes that offset exact instead of
/// an estimate that drifts further out of step the longer the song runs.
const _rowHeight = 68.0;

/// Reads the player if one is in scope.
///
/// The sheet is normally opened from the player, so the controller is always
/// there in the app. Widget tests mount it on its own, where an unguarded
/// lookup would throw, so the absence of a player is treated as "no position
/// to follow" rather than a bug.
PlayerController? playerOrNull(BuildContext context, {bool listen = true}) {
  try {
    return listen ? context.watch<PlayerController>() : context.read<PlayerController>();
  } catch (_) {
    return null;
  }
}

/// Shows the words for the track that was playing when it was opened.
///
/// The fetch is deliberately forgiving: a song can lose its lyrics at any
/// time, and an error page for a feature the listener only poked at would be
/// worse than an empty one.
///
/// When the sheet has timing data it becomes a karaoke view: the line being
/// sung is highlighted and fills as it goes, the list follows the audio, and
/// tapping a line seeks there. Without timing it degrades to the plain scrolled
/// sheet it always was.
class LyricsScreen extends StatefulWidget {
  const LyricsScreen({super.key, required this.song, this.resolver});

  final Song song;

  /// Injected in tests so the screen never reaches the network. Production
  /// callers leave it null and the screen builds one from the api provider.
  final LyricsResolver? resolver;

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
  LyricsResolver? _resolver;

  /// Cache for the converted lines so a rebuild does not re-run the tables.
  String _linesKey = '';
  List<String> _lines = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolver ??= widget.resolver ?? LyricsResolver(api: context.read<YtMusicApi>());
  }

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
    final resolver = _resolver;
    if (resolver == null) return;
    try {
      final lyrics = await resolver.resolve(
        widget.song,
        duration: playerOrNull(context, listen: false)?.duration,
      );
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

  /// Renders the words to a PNG and hands it to the system share sheet.
  ///
  /// The card is mounted into the overlay only for the moment it takes to
  /// photograph it: keeping a duplicate copy of the song title and every line
  /// in the tree at all times would confuse accessibility and make the page's
  /// own text ambiguous to find.
  Future<void> _share(List<String> lines, String attribution) async {
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;

    final key = GlobalKey();
    final entry = OverlayEntry(
      builder: (_) => Positioned(
        left: -4000,
        top: 0,
        child: RepaintBoundary(
          key: key,
          child: _ShareCard(
            song: widget.song,
            lines: lines,
            attribution: attribution,
          ),
        ),
      ),
    );

    overlay.insert(entry);
    try {
      // One frame for the card to lay out and paint before it is read back.
      await WidgetsBinding.instance.endOfFrame;
      final boundary = key.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary) return;

      final image = await boundary.toImage(pixelRatio: 3);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return;

      final file = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}aria-lyrics.png',
      );
      await file.writeAsBytes(data.buffer.asUint8List());
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'image/png')],
          text: '${widget.song.title} · ${widget.song.artist}',
        ),
      );
    } catch (_) {
      // Sharing is a convenience; a device with no share target should not see
      // an error for it.
    } finally {
      entry.remove();
    }
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.song;
    final lyrics = _lyrics;
    final settings = context.watch<AppSettings>();
    final lines = _displayLines(settings);
    final timed = lyrics?.timedLines ?? const <LyricLine>[];
    final attribution = lyrics == null
        ? ''
        : (lyrics.attribution.isEmpty
              ? 'Lyrics from ${lyrics.source.label}'
              : lyrics.attribution);
    final canShare = lyrics != null && !lyrics.isEmpty;

    return CupertinoPageScaffold(
      backgroundColor: AppleColors.backgroundOf(context),
      child: ArtworkBackdrop(
        imageUrl: song.imageUrl,
        blurSigma: 60,
        opacity: 0.94,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            CustomScrollView(
              slivers: [
                CupertinoSliverNavigationBar(
                  largeTitle: const Text('Lyrics'),
                  backgroundColor: AppleColors.backgroundOf(
                    context,
                  ).withValues(alpha: 0.72),
                  border: null,
                  trailing: canShare
                      ? CupertinoButton(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(36, 36),
                          onPressed: () => _share(lines, attribution),
                          child: const Icon(
                            CupertinoIcons.square_arrow_up,
                            size: 22,
                          ),
                        )
                      : null,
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
                          style: AppleText.subhead(context).copyWith(
                            color: AppleColors.secondaryLabelOf(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_loading)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: CupertinoActivityIndicator(radius: 13),
                    ),
                  )
                else if (lyrics == null || lyrics.isEmpty)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: StateMessage(
                      icon: CupertinoIcons.quote_bubble,
                      title: 'No lyrics',
                      message: 'No words were found for this track.',
                    ),
                  )
                else if (timed.isNotEmpty)
                  SliverFillRemaining(
                    hasScrollBody: true,
                    child: _KaraokePane(lines: timed, attribution: attribution),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(24, 26, 24, 44),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => index == lines.length
                            ? _Attribution(text: attribution)
                            : Padding(
                                padding: const EdgeInsets.only(bottom: 14),
                                child: Text(
                                  lines[index],
                                  style: AppleText.title3(context).copyWith(
                                    height: 1.35,
                                    fontWeight: FontWeight.w600,
                                    color: AppleColors.labelOf(context),
                                  ),
                                ),
                              ),
                        childCount: lines.length + 1,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The scrolling karaoke list.
///
/// Kept separate from [LyricsScreen] so the position-driven rebuild is confined
/// to this subtree: the header and the nav bar have no reason to repaint four
/// times a second.
class _KaraokePane extends StatefulWidget {
  const _KaraokePane({required this.lines, required this.attribution});

  final List<LyricLine> lines;
  final String attribution;

  @override
  State<_KaraokePane> createState() => _KaraokePaneState();
}

class _KaraokePaneState extends State<_KaraokePane> {
  final _scroll = ScrollController();
  int _active = -1;

  /// Off while the listener reads ahead, so the list does not yank itself back
  /// to the current line under their thumb.
  bool _follow = true;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Centres [index] in the viewport.
  void _centre(int index) {
    if (!_scroll.hasClients) return;
    final viewport = _scroll.position.viewportDimension;
    final target = (index * _rowHeight) - (viewport - _rowHeight) / 2;
    _scroll.animateTo(
      target.clamp(
        _scroll.position.minScrollExtent,
        _scroll.position.maxScrollExtent,
      ),
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final player = playerOrNull(context);
    final settings = context.watch<AppSettings>();

    final position = player?.position ?? Duration.zero;
    // A positive offset means the words are running late, so the timeline is
    // read that much further back.
    final at = position - settings.lyricsOffset;
    final active = Lrc.activeIndex(widget.lines, at);
    final fill = active < 0 ? 0.0 : Lrc.fillOf(widget.lines[active], at);

    if (active != _active) {
      _active = active;
      if (_follow && active >= 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _centre(active));
      }
    }

    return Column(
      children: [
        Expanded(
          child: Stack(
            children: [
              NotificationListener<ScrollNotification>(
                onNotification: (note) {
                  // Any drag the listener starts hands control over to them
                  // until they ask to follow again.
                  if (note is ScrollStartNotification &&
                      note.dragDetails != null &&
                      _follow) {
                    setState(() => _follow = false);
                  }
                  return false;
                },
                child: ListView.builder(
                  controller: _scroll,
                  itemExtent: _rowHeight,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: widget.lines.length,
                  itemBuilder: (context, index) {
                    final line = widget.lines[index];
                    return _LyricRow(
                      text: line.isBlank ? '♪' : line.text,
                      active: index == active,
                      sung: active >= 0 && index < active,
                      fill: index == active ? fill : (index < active ? 1 : 0),
                      onTap: player == null
                          ? null
                          : () => player.seek(line.start + settings.lyricsOffset),
                    );
                  },
                ),
              ),
              if (!_follow)
                Positioned(
                  right: 16,
                  bottom: 8,
                  child: CupertinoButton(
                    padding: EdgeInsets.zero,
                    onPressed: () {
                      setState(() => _follow = true);
                      if (_active >= 0) _centre(_active);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: AppleColors.fillOf(context),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.location_fill,
                            size: 13,
                            color: AppleColors.labelOf(context),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            'Follow',
                            style: AppleText.caption(context).copyWith(
                              fontWeight: FontWeight.w600,
                              color: AppleColors.labelOf(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        _OffsetBar(attribution: widget.attribution),
      ],
    );
  }
}

/// One line of the karaoke list.
///
/// The sweep is painted by masking a copy of the same text with a two-stop
/// gradient, which fills the words left to right without a shader or a
/// per-character layout.
class _LyricRow extends StatelessWidget {
  const _LyricRow({
    required this.text,
    required this.active,
    required this.sung,
    required this.fill,
    this.onTap,
  });

  final String text;
  final bool active;
  final bool sung;
  final double fill;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final label = AppleColors.labelOf(context);
    final dim = AppleColors.tertiaryLabelOf(context);
    final brand = AppleColors.brandOf(context);
    // Long lines are set a touch smaller so two of them still fit the row.
    final size = text.length > 34 ? 19.0 : 21.0;

    Widget body = Text(
      text,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: size,
        height: 1.25,
        fontWeight: active ? FontWeight.w700 : FontWeight.w600,
        letterSpacing: 0.2,
        color: sung ? dim : label,
      ),
    );

    if (active && fill > 0 && fill < 1) {
      body = ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (bounds) => LinearGradient(
          colors: [brand, brand, label, label],
          stops: [0, fill, fill, 1],
        ).createShader(bounds),
        child: body,
      );
    } else if (active && fill < 1) {
      body = DefaultTextStyle.merge(
        style: TextStyle(color: brand),
        child: body,
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Align(alignment: Alignment.centerLeft, child: body),
      ),
    );
  }
}

/// The timeline nudge plus the provider credit.
class _OffsetBar extends StatelessWidget {
  const _OffsetBar({required this.attribution});

  final String attribution;

  static const _step = 500;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final tint = AppleColors.secondaryLabelOf(context);

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 20, 6),
        child: Row(
          children: [
            CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(40, 40),
              onPressed: () =>
                  settings.setLyricsOffset(settings.lyricsOffsetMs - _step),
              child: Icon(CupertinoIcons.minus_circle, size: 20, color: tint),
            ),
            CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(64, 40),
              onPressed: () => settings.setLyricsOffset(0),
              child: Text(
                'Timing ${settings.lyricsOffsetLabel}',
                style: AppleText.caption(context).copyWith(color: tint),
              ),
            ),
            CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(40, 40),
              onPressed: () =>
                  settings.setLyricsOffset(settings.lyricsOffsetMs + _step),
              child: Icon(CupertinoIcons.plus_circle, size: 20, color: tint),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                attribution,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: AppleText.caption(
                  context,
                ).copyWith(color: AppleColors.tertiaryLabelOf(context)),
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

/// The picture behind "share lyrics".
class _ShareCard extends StatelessWidget {
  const _ShareCard({
    required this.song,
    required this.lines,
    required this.attribution,
  });

  final Song song;
  final List<String> lines;
  final String attribution;

  @override
  Widget build(BuildContext context) {
    // Fixed width and explicit colours: the card is photographed, so it must
    // not depend on the ambient theme of the device it is rendered on.
    const ink = Color(0xFFFFFFFF);
    const soft = Color(0xB3FFFFFF);
    const faint = Color(0x66FFFFFF);
    final body = lines
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .take(14)
        .join('\n');

    return Container(
      width: 360,
      padding: const EdgeInsets.fromLTRB(28, 30, 28, 26),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFF3B6B), Color(0xFF8E2DE2), Color(0xFF1B1035)],
          stops: [0, 0.55, 1],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            song.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: ink,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            song.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: soft, fontSize: 14),
          ),
          const SizedBox(height: 18),
          Text(
            body,
            style: const TextStyle(
              color: ink,
              fontSize: 15,
              height: 1.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: Text(
                  attribution,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: faint, fontSize: 11),
                ),
              ),
              const Text(
                'Aria',
                style: TextStyle(
                  color: faint,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
