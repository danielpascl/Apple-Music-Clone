import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/lyrics.dart';
import '../../models/song.dart';
import '../../services/app_settings.dart';
import '../../services/hanzi.dart';
import '../../services/lrc.dart';
import '../../services/lyrics_extras.dart';
import '../../services/lyrics_resolver.dart';
import '../../services/player_controller.dart';
import '../../services/yt_music_api.dart';
import '../apple_theme.dart';
import '../nav.dart';
import '../widgets/ios_share_anchor.dart';
import '../widgets/share_lyrics_sheet.dart';

/// Height of the words themselves in a karaoke row.
///
/// The list scrolls itself to the line being sung, so a known height makes that
/// offset exact instead of an estimate that drifts further out of step the
/// longer the song runs. Rows that carry a romanisation or a translation add a
/// fixed band below this one, which keeps the maths whole-numbered.
const _rowHeight = 68.0;

/// Band height for one sub-line, and the gap above it.
const _subHeight = 24.0;
const _subGap = 2.0;

/// Reads the player if one is in scope.
///
/// The sheet is normally opened from the player, so the controller is always
/// there in the app. Widget tests mount it on its own, where an unguarded
/// lookup would throw, so the absence of a player is treated as "no position
/// to follow" rather than a bug.
PlayerController? playerOrNull(BuildContext context, {bool listen = true}) {
  try {
    return listen
        ? context.watch<PlayerController>()
        : context.read<PlayerController>();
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

  /// Romanisation and translation for the timed lines, fetched once per
  /// language pair and reused until the listener changes it.
  LyricsExtras _extras = const LyricsExtras();
  LyricsTranslator? _translator;
  String _extrasKey = '';

  /// Cache for the converted lines so a rebuild does not re-run the tables.
  String _plainKey = '';
  List<String> _plainLines = const [];

  /// Same idea for the timed lines, which the share picker indexes into.
  String _timedDisplayKey = '';
  List<String> _timedDisplay = const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolver ??=
        widget.resolver ?? LyricsResolver(api: context.read<YtMusicApi>());
    _syncExtras(context.watch<AppSettings>());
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
    final key = '${settings.lyricsScript}|${settings.region}|${lyrics.text}';
    if (key == _plainKey) return _plainLines;
    _plainKey = key;
    _plainLines = _inScript(lyrics.lines, settings, lyrics.text);
    return _plainLines;
  }

  /// The timed lines rewritten to the same script, so a picked line prints the
  /// way it is shown on screen rather than the way the catalogue spells it.
  List<String> _timedDisplayLines(AppSettings settings, List<LyricLine> timed) {
    final key =
        '${identityHashCode(_lyrics)}|${settings.lyricsScript}|'
        '${settings.region}|${timed.length}';
    if (key == _timedDisplayKey) return _timedDisplay;
    _timedDisplayKey = key;
    _timedDisplay = _inScript(
      [for (final line in timed) line.text],
      settings,
      '',
    );
    return _timedDisplay;
  }

  /// Rewrites [raw] into the script the listener has chosen, when the words are
  /// Chinese and the chosen form differs from what the source used.
  List<String> _inScript(
    List<String> raw,
    AppSettings settings,
    String sample,
  ) {
    if (raw.isEmpty) return raw;
    final probe = sample.isEmpty ? raw.join(' ') : sample;
    if (!Hanzi.isChinese(probe)) return raw;
    final target = Hanzi.targetFor(
      preference: settings.lyricsScript,
      region: settings.region,
    );
    final source = Hanzi.detect(probe);
    if (source == HanziScript.none || source == target) return raw;
    return [for (final line in raw) Hanzi.to(line, target)];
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
        _extrasKey = '';
      });
      _syncExtras(context.read<AppSettings>());
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _lyrics = null;
        _loading = false;
      });
    }
  }

  /// Fetches romanisation and translation for the current track, when the
  /// listener has asked for either and there are timed lines to attach them to.
  ///
  /// Called whenever the lyrics or the language pair changes; the guard on
  /// [_extrasKey] keeps a plain rebuild from asking the network again.
  void _syncExtras(AppSettings settings) {
    final lines = _lyrics?.timedLines ?? const <LyricLine>[];
    if (lines.isEmpty || !settings.wantsLyricsExtras) {
      if (_extras.isEmpty) return;
      setState(() => _extras = const LyricsExtras());
      return;
    }

    final key =
        '${_lyrics.hashCode}|${settings.lyricsTranslation}|'
        '${settings.lyricsRomanization}';
    if (key == _extrasKey) return;
    _extrasKey = key;

    final translator = _translator ??= LyricsTranslator();
    final target = settings.lyricsTranslation;
    final romanize = settings.lyricsRomanization;
    unawaited(
      translator
          .extrasFor(
            lines,
            target: target,
            romanize: romanize,
            cacheKey: widget.song.id,
          )
          .then((extras) {
            // A slower earlier request can land after a newer one; only the
            // answer for the pair still on screen is allowed through.
            if (!mounted || key != _extrasKey) return;
            setState(() => _extras = extras);
          }),
    );
  }

  /// Opens the line picker, preselecting the line being sung so the common case
  /// — share what you are hearing — takes one tap fewer.
  void _share(List<String> lines, Rect? sharePositionOrigin) {
    final player = playerOrNull(context, listen: false);
    final settings = context.read<AppSettings>();
    final at = (player?.position ?? Duration.zero) - settings.lyricsOffset;
    final timed = _lyrics?.timedLines ?? const <LyricLine>[];

    // The picker's index has to mean the same thing as the one the player
    // reports, and timed lines keep their blank spacer rows while the display
    // lines drop them. Share the timed text whenever there is any, so the
    // preselected line is the line actually being sung.
    final canTime = timed.isNotEmpty;
    final shareLines = canTime ? _timedDisplayLines(settings, timed) : lines;
    final index = canTime ? Lrc.activeIndex(timed, at) : null;

    showShareLyrics(
      context,
      song: widget.song,
      lines: shareLines,
      attribution: _attribution,
      initialIndex: index != null && index >= 0 ? index : null,
      sharePositionOrigin: sharePositionOrigin,
    );
  }

  /// Provider credit, or a generic line when the source did not name one.
  String get _attribution {
    final lyrics = _lyrics;
    if (lyrics == null) return '';
    return lyrics.attribution.isEmpty
        ? 'Lyrics from ${lyrics.source.label}'
        : lyrics.attribution;
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.song;
    final lyrics = _lyrics;
    final settings = context.watch<AppSettings>();
    final lines = _displayLines(settings);
    final timed = lyrics?.timedLines ?? const <LyricLine>[];
    final attribution = _attribution;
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
                          onPressed: () => _share(lines, globalRectOf(context)),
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
                    child: _KaraokePane(
                      lines: timed,
                      extras: _extras,
                      attribution: attribution,
                    ),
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
  const _KaraokePane({
    required this.lines,
    required this.extras,
    required this.attribution,
  });

  final List<LyricLine> lines;
  final LyricsExtras extras;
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

  /// Distance from the top of the viewport at which the sung line is kept, so
  /// the line just finished stays visible above it. Apple Music anchors rather
  /// than centres: centring hides the line the listener just sang, and the
  /// blur behind it is exactly what makes the current line legible.
  static const _exposed = _rowHeight + 8;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// How many sub-lines row [index] carries: 0, 1 or 2.
  int _subCount(int index) {
    var count = 0;
    if (widget.extras.romanizedAt(index) != null) count++;
    if (widget.extras.translatedAt(index) != null) count++;
    return count;
  }

  /// Vertical offset of row [index] from the top of the list.
  ///
  /// Rows are not all the same height once sub-lines are in play, so the
  /// scroll target has to be summed rather than multiplied. The padding at the
  /// top of the list is included because it shifts every row down.
  double _top(int index, EdgeInsets padding) {
    var y = padding.top;
    for (var i = 0; i < index; i++) {
      y += _rowHeight + _subCount(i) * _subHeight;
    }
    return y;
  }

  /// Scrolls so the line being sung sits [_exposed] below the top edge.
  void _anchor(int index) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final target =
        _top(index, _padding) - _exposed + position.viewportDimension * 0.06;
    _scroll.animateTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
    );
  }

  static const _padding = EdgeInsets.symmetric(vertical: 8);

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
        WidgetsBinding.instance.addPostFrameCallback((_) => _anchor(active));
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
                  padding: _padding,
                  itemCount: widget.lines.length,
                  itemBuilder: (context, index) {
                    final line = widget.lines[index];
                    final romanized = widget.extras.romanizedAt(index);
                    final translated = widget.extras.translatedAt(index);
                    return _LyricRow(
                      text: line.isBlank ? '♪' : line.text,
                      romanized: romanized,
                      translated: translated,
                      active: index == active,
                      fill: index == active ? fill : (index < active ? 1 : 0),
                      // Signed: negative lines have been sung, positive ones
                      // are still ahead. The focus maths needs the direction.
                      distance: active < 0 ? null : index - active,
                      onTap: player == null
                          ? null
                          : () =>
                                player.seek(line.start + settings.lyricsOffset),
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
                      if (_active >= 0) _anchor(_active);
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

/// One line of the karaoke list, with any sub-lines under it.
///
/// The sweep is painted by masking a copy of the same text with a two-stop
/// gradient, which fills the words left to right without a shader or a
/// per-character layout.
class _LyricRow extends StatelessWidget {
  const _LyricRow({
    required this.text,
    required this.romanized,
    required this.translated,
    required this.active,
    required this.fill,
    required this.distance,
    this.onTap,
  });

  final String text;
  final String? romanized;
  final String? translated;
  final bool active;
  final double fill;

  /// Lines away from the one being sung; negative for already-sung lines and
  /// null before the first line starts.
  final int? distance;

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final label = AppleColors.labelOf(context);
    final dim = AppleColors.tertiaryLabelOf(context);
    final brand = AppleColors.brandOf(context);
    // Long lines are set a touch smaller so two of them still fit the row.
    final size = text.length > 34 ? 19.0 : 21.0;
    final sung = (distance ?? 0) < 0;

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

    final subs = <Widget>[
      if (romanized != null) _SubLine(text: romanized!, tone: _Tone.romanized),
      if (translated != null)
        _SubLine(text: translated!, tone: _Tone.translated),
    ];

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: _LyricFocus(
        distance: distance,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: _rowHeight,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Align(alignment: Alignment.centerLeft, child: body),
              ),
            ),
            for (final sub in subs)
              Padding(
                padding: const EdgeInsets.only(
                  left: 24,
                  right: 24,
                  top: _subGap,
                ),
                child: SizedBox(height: _subHeight - _subGap, child: sub),
              ),
          ],
        ),
      ),
    );
  }
}

enum _Tone { romanized, translated }

/// A romanised or translated line under the words it belongs to.
class _SubLine extends StatelessWidget {
  const _SubLine({required this.text, required this.tone});

  final String text;
  final _Tone tone;

  @override
  Widget build(BuildContext context) {
    // The translation carries the meaning so it is set stronger than the
    // romanisation, which is only a pronunciation aid. Both stay translucent
    // white: the pane always sits over blurred artwork, so a theme colour would
    // fight the backdrop.
    final ink = tone == _Tone.translated
        ? const Color(0xC7FFFFFF)
        : const Color(0x9EFFFFFF);

    return Align(
      alignment: Alignment.centerLeft,
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 14,
          height: 1.4,
          fontWeight: FontWeight.w500,
          color: ink,
        ),
      ),
    );
  }
}

/// Dims and blurs a line by its distance from the one being sung.
///
/// Blur is what separates the current line from the rest: a plain grey line
/// still reads as text and competes with the words being sung, while a blurred
/// one turns into a soft band of colour. Both blur and alpha animate, so a line
/// sharpens into focus as it approaches.
///
/// Alpha is applied outside the blur. Fading a blurred layer smears its edges
/// into the neighbouring rows; blurring an already-faded layer keeps the falloff
/// inside the row.
class _LyricFocus extends StatelessWidget {
  const _LyricFocus({required this.distance, required this.child});

  final int? distance;
  final Widget child;

  /// Fraction of an em of blur added per line of distance.
  static const _perLineEm = 0.095;

  /// Ceiling on the blur so a far-away line does not dissolve completely.
  static const _maxEm = 0.45;

  /// Size the maths is expressed against, matching the row's body text.
  static const _em = 21.0;

  @override
  Widget build(BuildContext context) {
    final d = distance;
    // Before the first line starts there is no current line; the list is shown
    // fully readable so the listener can read ahead into the intro.
    if (d == null) return child;

    // A sung line recedes faster than an upcoming one: it has already been
    // read, so it should get out of the way instead of competing.
    final lines = d == 0 ? 0 : (d < 0 ? d.abs() + 1 : d);

    return TweenAnimationBuilder<double>(
      tween: Tween(end: lines.toDouble()),
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOut,
      child: child,
      builder: (context, value, child) {
        final blur = (_em * value * _perLineEm).clamp(0.0, _em * _maxEm);
        final alpha = (1.0 - value * 0.25).clamp(0.25, 1.0);
        if (blur < 0.05) return Opacity(opacity: alpha, child: child);
        return Opacity(
          opacity: alpha,
          child: ImageFiltered(
            // Unbounded on purpose: a bounded blur clips each glyph to its own
            // square, which shows as sliced edges on thick strokes.
            imageFilter: ui.ImageFilter.blur(
              sigmaX: blur,
              sigmaY: blur,
              tileMode: TileMode.decal,
            ),
            child: child,
          ),
        );
      },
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
