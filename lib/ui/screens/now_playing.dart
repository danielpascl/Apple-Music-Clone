import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/song.dart';
import '../../services/app_settings.dart';
import '../../services/library_store.dart';
import '../../services/playback_clock.dart';
import '../../services/player_controller.dart';
import '../../services/search_router.dart';
import '../apple_theme.dart';
import '../nav.dart';
import '../widgets/aria_slider.dart';
import '../widgets/artwork.dart';
import '../widgets/playback_options.dart';
import '../widgets/track_row.dart';
import '../widgets/video_stage.dart';
import 'lyrics_screen.dart';

class NowPlayingScreen extends StatefulWidget {
  const NowPlayingScreen({super.key});

  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen> {
  bool _showQueue = false;

  @override
  Widget build(BuildContext context) {
    return Consumer<PlayerController>(
      builder: (context, player, _) {
        final song = player.current;
        if (song == null) {
          return CupertinoPageScaffold(
            backgroundColor: AppleColors.backgroundOf(context),
            navigationBar: CupertinoNavigationBar(
              middle: const Text('Now Playing'),
              backgroundColor: AppleColors.backgroundOf(context),
              border: null,
            ),
            child: const StateMessage(
              icon: CupertinoIcons.music_note,
              title: 'Nothing is playing',
              message: 'Pick a song to get started.',
            ),
          );
        }

        return CupertinoPageScaffold(
          backgroundColor: AppleColors.backgroundOf(context),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 340),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: _playerContentTransition,
            child: _showQueue
                ? _QueueView(
                    key: const ValueKey('queue'),
                    player: player,
                    onClose: () => setState(() => _showQueue = false),
                  )
                : _PlayerView(
                    key: const ValueKey('player'),
                    song: song,
                    player: player,
                    onOpenQueue: () => setState(() => _showQueue = true),
                  ),
          ),
        );
      },
    );
  }
}

Widget _playerContentTransition(Widget child, Animation<double> animation) {
  return FadeTransition(
    opacity: animation,
    child: SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0, 0.025),
        end: Offset.zero,
      ).animate(animation),
      child: child,
    ),
  );
}

Future<void> openNowPlaying(BuildContext context) {
  return Navigator.of(context, rootNavigator: true).push(
    CupertinoPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => const NowPlayingScreen(),
    ),
  );
}

/// Which axis a pointer drag belongs to, once it has moved past [slop].
///
/// Deciding once and keeping the answer for the whole gesture is what stops a
/// slightly diagonal skip from also nudging the page downwards, and stops a
/// vertical drag from being read as both a scroll and a dismiss.
Axis? swipeAxisFor(Offset delta, {double slop = 12}) {
  if (delta.distance < slop) return null;
  return delta.dy.abs() > delta.dx.abs() ? Axis.vertical : Axis.horizontal;
}

/// What a horizontal flick asks for.
enum SwipeSkip { none, next, previous }

/// Left is next, right is previous — the same way the transport buttons read.
///
/// The threshold keeps a slow, short drag (someone scrubbing the artwork, or a
/// slider that lost the arena) from skipping a track.
SwipeSkip skipFor(double velocity, {double threshold = 300}) {
  if (velocity < -threshold) return SwipeSkip.next;
  if (velocity > threshold) return SwipeSkip.previous;
  return SwipeSkip.none;
}

/// The same decision for a slow drag that still travelled a long way: a
/// deliberate half-page swipe should skip even when the finger is unhurried.
SwipeSkip skipForDrag(
  double distance, {
  required double width,
  double fraction = 0.28,
}) {
  if (width <= 0) return SwipeSkip.none;
  final limit = width * fraction;
  if (distance < -limit) return SwipeSkip.next;
  if (distance > limit) return SwipeSkip.previous;
  return SwipeSkip.none;
}

/// Velocity first, then distance — a flick decides immediately, a slow swipe
/// gets there once it has covered enough of the page.
SwipeSkip resolveSkip({
  required double velocity,
  required double distance,
  required double width,
}) {
  final flick = skipFor(velocity);
  if (flick != SwipeSkip.none) return flick;
  return skipForDrag(distance, width: width);
}

class _PlayerView extends StatefulWidget {
  const _PlayerView({
    super.key,
    required this.song,
    required this.player,
    required this.onOpenQueue,
  });

  final Song song;
  final PlayerController player;
  final VoidCallback onOpenQueue;

  @override
  State<_PlayerView> createState() => _PlayerViewState();
}

class _PlayerViewState extends State<_PlayerView>
    with SingleTickerProviderStateMixin {
  final _scroll = ScrollController();

  /// Pointer tracking for swipe-down-to-minimise.
  ///
  /// The body is a scroll view, and a scroll view that still has upward travel
  /// wins every vertical drag it is offered, so a gesture detector on top of it
  /// would never see the swipe. Observing raw pointers instead sidesteps the
  /// arena without stealing anything: sliders, rows and buttons keep working,
  /// and the page only reacts once the drag is clearly a downward flick at the
  /// top of the content — exactly where a scroll can no longer happen.
  late final AnimationController _drag = AnimationController(
    vsync: this,
    lowerBound: 0,
    upperBound: _maxDrag,
  );
  Offset? _downAt;

  /// Where the current pointer started, kept even while the body is scrolled.
  /// The dismiss needs the content at the top, but the axis still has to be
  /// learned everywhere: otherwise a downward swipe on a scrolled page never
  /// locks vertical, and its sideways velocity noise resolves into a skip.
  Offset? _axisOrigin;
  Axis? _axis;
  bool _popped = false;

  /// Net horizontal travel of the current swipe, fed by the drag recogniser.
  /// The recogniser (rather than raw pointers) is what keeps the scrubber and
  /// volume sliders safe: they win the gesture arena, so a scrub never looks
  /// like a skip.
  double _travel = 0;

  /// Far enough to read as deliberate, short enough that it does not feel
  /// like the page is ignoring the gesture.
  static const _dismissDistance = 90.0;
  static const _maxDrag = 400.0;

  @override
  void dispose() {
    _scroll.dispose();
    _drag.dispose();
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent event) {
    _axis = null;
    _travel = 0;
    // A pop can be refused (nothing left to pop), which leaves this page alive;
    // starting a fresh gesture should not inherit that dead state.
    _popped = false;
    _axisOrigin = event.position;
    // A scrolled list owns the downward drag, so leave the gesture alone until
    // the content is back at the top.
    _downAt = _scroll.hasClients && _scroll.offset > 0 ? null : event.position;
  }

  void _onPointerMove(PointerMoveEvent event) {
    // Learn the axis from every pointer, even one the dismiss is not allowed
    // to act on yet, so the drag recogniser cannot resolve a vertical swipe
    // into a skip just because the page happened to be scrolled.
    final origin = _axisOrigin;
    if (origin != null) {
      _axis ??= swipeAxisFor(event.position - origin);
    }

    final start = _downAt;
    if (start == null || _popped) return;
    // A vertical dismiss owns this pointer. Clearing the horizontal travel
    // here means the drag recogniser cannot resolve a leftover flick into a
    // skip when the page is being minimised.
    if (_axis == Axis.vertical) {
      _travel = 0;
      return;
    }

    // The moment the body starts scrolling, the gesture belongs to the scroll
    // view — abandon it rather than fight for the same drag.
    if (_scroll.hasClients && _scroll.offset > 0) {
      _downAt = null;
      _settle();
      return;
    }

    final delta = event.position - start;

    // Lock to one axis for the whole gesture so a slightly diagonal skip does
    // not also nudge the page downwards.
    _axis ??= swipeAxisFor(delta);
    if (_axis != Axis.vertical) return;
    if (delta.dy <= 0) {
      _settle();
      return;
    }
    _drag.value = delta.dy;
    if (delta.dy >= _dismissDistance) {
      _popped = true;
      _travel = 0;
      // Hand the rest of the motion to the route's own dismiss transition.
      _drag.value = 0;
      Navigator.of(context).maybePop();
    }
  }

  void _settle() {
    if (_popped || _drag.value == 0) return;
    _drag.animateTo(
      0,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
    );
  }

  void _onPointerEnd(PointerEvent event) {
    _downAt = null;
    // A horizontal drag is resolved on pointer-up, after raw pointers fire.
    // Clearing the travel here would erase the measurement the drag
    // recogniser just made, so leave it for the drag-end handler.
    _axisOrigin = null;
    _settle();
  }

  void _onHorizontalDragStart(DragStartDetails details) {
    // A mostly-vertical swipe can still win the horizontal arena for a few
    // pixels. Refuse it outright once the raw pointer locked a vertical axis.
    if (_popped || _axis == Axis.vertical) return;
    _travel = 0;
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    if (_popped || _axis == Axis.vertical) return;
    _travel += details.delta.dx;
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    // Only refuse a gesture the pointer tracker actually locked to the
    // vertical axis. An unresolved axis is allowed through so a genuine
    // horizontal flick is never lost when a child widget consumed the raw
    // pointer events before the axis could be learned.
    if (_popped || _axis == Axis.vertical) {
      _travel = 0;
      return;
    }
    final width = MediaQuery.sizeOf(context).width;
    final skip = resolveSkip(
      velocity: details.primaryVelocity ?? 0,
      distance: _travel,
      width: width,
    );
    _travel = 0;
    switch (skip) {
      case SwipeSkip.next:
        widget.player.next();
      case SwipeSkip.previous:
        widget.player.previous();
      case SwipeSkip.none:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.song;
    final player = widget.player;
    final library = context.watch<LibraryStore>();
    final isFav = library.isFavourite(song);
    final total = player.duration ?? song.duration;

    return Stack(
      fit: StackFit.expand,
      children: [
        ArtworkBackdrop(imageUrl: song.imageUrl, opacity: 0.72),
        Listener(
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerEnd,
          onPointerCancel: _onPointerEnd,
          child: GestureDetector(
            // Horizontal only: the vertical axis belongs to the scroll view and
            // the dismiss listener above.
            onHorizontalDragStart: _onHorizontalDragStart,
            onHorizontalDragUpdate: _onHorizontalDragUpdate,
            onHorizontalDragEnd: _onHorizontalDragEnd,
            child: AnimatedBuilder(
              animation: _drag,
              builder: (context, child) {
                final dragged = _drag.value;
                if (dragged == 0) return child!;
                // The page follows the finger and fades out a little, which is
                // what makes the swipe read as "putting the player away".
                return Transform.translate(
                  offset: Offset(0, dragged),
                  child: Opacity(
                    opacity: 1 - (dragged / _maxDrag) * 0.55,
                    child: child,
                  ),
                );
              },
              child: SafeArea(
                child: Column(
                  children: [
                    _TopBar(onOpenQueue: widget.onOpenQueue),
                    Expanded(
                      child: SingleChildScrollView(
                        controller: _scroll,
                        padding: const EdgeInsets.symmetric(horizontal: 26),
                        child: Column(
                          children: [
                            const SizedBox(height: 4),
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 360),
                              switchInCurve: Curves.easeOutCubic,
                              switchOutCurve: Curves.easeInCubic,
                              transitionBuilder: (child, animation) =>
                                  FadeTransition(
                                    opacity: animation,
                                    child: ScaleTransition(
                                      scale: Tween<double>(
                                        begin: 0.97,
                                        end: 1,
                                      ).animate(animation),
                                      child: child,
                                    ),
                                  ),
                              child: context.watch<AppSettings>().videoEnabled
                                  ? VideoStage(
                                      key: ValueKey('video-${song.id}'),
                                      song: song,
                                      player: player,
                                      size: _artSize(context),
                                    )
                                  : AlbumArt(
                                      key: ValueKey('art-${song.id}'),
                                      imageUrl: song.imageUrl,
                                      size: _artSize(context),
                                      radius: 12,
                                      shadow: true,
                                    ),
                            ),
                            const SizedBox(height: 30),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: AnimatedSize(
                                    duration: const Duration(milliseconds: 260),
                                    curve: Curves.easeOutCubic,
                                    alignment: Alignment.topLeft,
                                    child: AnimatedSwitcher(
                                      duration: const Duration(
                                        milliseconds: 300,
                                      ),
                                      switchInCurve: Curves.easeOutCubic,
                                      switchOutCurve: Curves.easeInCubic,
                                      transitionBuilder:
                                          _playerContentTransition,
                                      child: SizedBox(
                                        key: ValueKey(song.id),
                                        width: double.infinity,
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            _NowPlayingTitle(
                                              title: song.title,
                                              style: AppleText.title2(context),
                                            ),
                                            const SizedBox(height: 3),
                                            _ArtistLink(song: song),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                CupertinoButton(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(34, 34),
                                  pressedOpacity: 0.4,
                                  onPressed: () =>
                                      library.toggleFavourite(song),
                                  child: Icon(
                                    isFav
                                        ? CupertinoIcons.heart_fill
                                        : CupertinoIcons.heart,
                                    size: 24,
                                    color: isFav
                                        ? AppleColors.brandOf(context)
                                        : AppleColors.secondaryLabelOf(context),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 18),
                            _Scrubber(player: player, total: total),
                            const SizedBox(height: 10),
                            if (player.error != null) ...[
                              _ErrorNotice(
                                message: player.error!,
                                onRetry: player.retry,
                              ),
                              const SizedBox(height: 10),
                            ],
                            _Transport(player: player),
                            const SizedBox(height: 16),
                            _VolumeSlider(player: player),
                            const SizedBox(height: 22),
                            _BottomActions(song: song),
                            const SizedBox(height: 24),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  double _artSize(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final height = MediaQuery.sizeOf(context).height;
    final byWidth = width - 52;
    final byHeight = height * 0.42;
    return (byWidth < byHeight ? byWidth : byHeight).clamp(160.0, 420.0);
  }
}

class _NowPlayingTitle extends StatefulWidget {
  const _NowPlayingTitle({required this.title, required this.style});

  final String title;
  final TextStyle style;

  @override
  State<_NowPlayingTitle> createState() => _NowPlayingTitleState();
}

class _NowPlayingTitleState extends State<_NowPlayingTitle>
    with SingleTickerProviderStateMixin {
  static const _gap = 48.0;
  static const _pixelsPerSecond = 38.0;
  static const _pauseFraction = 0.12;

  late final AnimationController _controller = AnimationController(vsync: this);
  double? _configuredTravel;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _configureMarquee(double travel) {
    if (_configuredTravel != null && (_configuredTravel! - travel).abs() < 1) {
      return;
    }
    _configuredTravel = travel;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _controller.stop();
      if (travel <= 0) {
        _controller.value = 0;
        return;
      }
      _controller
        ..duration = Duration(
          milliseconds: ((travel / _pixelsPerSecond + 1) * 1000).round(),
        )
        ..value = 0
        ..repeat();
    });
  }

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final painter = TextPainter(
      text: TextSpan(text: widget.title, style: widget.style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    )..layout();

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final overflow = width.isFinite ? painter.width - width : 0.0;
        if (overflow <= 1) {
          _configureMarquee(0);
          return SizedBox(
            width: width,
            child: Text(
              widget.title,
              textAlign: TextAlign.start,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.clip,
              style: widget.style,
            ),
          );
        }

        final travel = painter.width + _gap;
        _configureMarquee(travel);
        return ClipRect(
          child: SizedBox(
            width: width,
            height: painter.height,
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final phase = _controller.value;
                final progress = phase <= _pauseFraction
                    ? 0.0
                    : (phase - _pauseFraction) / (1 - _pauseFraction);
                return Transform.translate(
                  offset: Offset(-travel * progress, 0),
                  child: OverflowBox(
                    alignment: Alignment.centerLeft,
                    minWidth: 0,
                    maxWidth: double.infinity,
                    child: SizedBox(
                      width: painter.width * 2 + _gap,
                      height: painter.height,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _textRun(painter.width, painter.height),
                          const SizedBox(width: _gap),
                          ExcludeSemantics(
                            child: _textRun(painter.width, painter.height),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _textRun(double width, double height) => SizedBox(
    width: width,
    height: height,
    child: Text(
      widget.title,
      textAlign: TextAlign.start,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.clip,
      style: widget.style,
    ),
  );
}

class _ArtistLink extends StatelessWidget {
  const _ArtistLink({required this.song});

  final Song song;

  /// Artist links hand the name to Search rather than opening a detail page.
  /// Channel ids that do not resolve to a real artist page used to leave the
  /// listener on an empty screen; a search always returns something playable.
  void _open(BuildContext context) {
    final navigator = Navigator.of(context);
    context.read<SearchRouter>().searchFor(song.artist);
    // Now Playing sits above the tab shell, so it has to step aside for the
    // Search tab it just asked for.
    navigator.maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _open(context),
      child: Text(
        song.artist,
        textAlign: TextAlign.start,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppleText.title3(context).copyWith(
          color: AppleColors.brandOf(context),
          fontWeight: FontWeight.w400,
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.onOpenQueue});

  final VoidCallback onOpenQueue;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 2),
      child: Row(
        children: [
          CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(44, 44),
            pressedOpacity: 0.4,
            onPressed: () => Navigator.of(context).maybePop(),
            child: Icon(
              CupertinoIcons.chevron_down,
              size: 22,
              color: AppleColors.labelOf(context),
            ),
          ),
          Expanded(
            child: Text(
              'NOW PLAYING',
              textAlign: TextAlign.center,
              style: AppleText.caption(
                context,
              ).copyWith(letterSpacing: 0.7, fontWeight: FontWeight.w600),
            ),
          ),
          CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(44, 44),
            pressedOpacity: 0.4,
            onPressed: onOpenQueue,
            child: Icon(
              CupertinoIcons.list_bullet,
              size: 22,
              color: AppleColors.labelOf(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _Scrubber extends StatefulWidget {
  const _Scrubber({required this.player, required this.total});

  final PlayerController player;
  final Duration total;

  @override
  State<_Scrubber> createState() => _ScrubberState();
}

class _ScrubberState extends State<_Scrubber> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final totalMs = widget.total.inMilliseconds;
    final positionMs = widget.player.position.inMilliseconds;
    final value =
        _dragging ??
        (totalMs <= 0 ? 0.0 : (positionMs / totalMs).clamp(0.0, 1.0));

    final seekable = totalMs > 0;

    return Column(
      children: [
        AriaSlider(
          value: value.isNaN ? 0 : value.toDouble(),
          // Nothing to seek to while the length is still unknown, so leave the
          // bar inert rather than letting the thumb snap back mid-play.
          onChanged: !seekable ? null : (v) => setState(() => _dragging = v),
          onChangeEnd: !seekable
              ? null
              : (v) {
                  widget.player.seekToFraction(v);
                  setState(() => _dragging = null);
                },
          activeColor: AppleColors.labelOf(context).withValues(alpha: 0.55),
          thumbColor: AppleColors.labelOf(context),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _fmt(
                  _dragging == null
                      ? widget.player.position
                      : Duration(milliseconds: (totalMs * _dragging!).round()),
                ),
              ),
              Text(_fmt(widget.total)),
            ],
          ),
        ),
      ],
    );
  }

  static String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString();
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}

/// A one-line failure notice with a retry, shown under the scrubber.
///
/// Playback used to fail completely silently: `PlayerController` set an error,
/// nothing read it, and the screen just sat there looking paused. Even a bare
/// message turns the next report into something diagnosable, and the retry
/// saves the listener from hunting for the song again.
class _ErrorNotice extends StatelessWidget {
  const _ErrorNotice({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: AppleColors.brandOf(context).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            CupertinoIcons.exclamationmark_circle_fill,
            size: 17,
            color: AppleColors.brandOf(context),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              message,
              style: AppleText.footnote(
                context,
              ).copyWith(color: AppleColors.labelOf(context)),
            ),
          ),
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            minimumSize: Size.zero,
            pressedOpacity: 0.4,
            onPressed: onRetry,
            child: Text(
              'Retry',
              style: AppleText.footnote(context).copyWith(
                color: AppleColors.brandOf(context),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Transport extends StatelessWidget {
  const _Transport({required this.player});

  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    final fg = AppleColors.labelOf(context);
    final active = AppleColors.brandOf(context);

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        CupertinoButton(
          padding: EdgeInsets.zero,
          pressedOpacity: 0.4,
          onPressed: () => player.setShuffle(!player.shuffleEnabled),
          child: Icon(
            CupertinoIcons.shuffle,
            size: 22,
            color: player.shuffleEnabled ? active : fg.withValues(alpha: 0.55),
          ),
        ),
        CupertinoButton(
          padding: EdgeInsets.zero,
          pressedOpacity: 0.4,
          onPressed: player.previous,
          child: Icon(CupertinoIcons.backward_fill, size: 30, color: fg),
        ),
        GestureDetector(
          onTap: player.toggle,
          child: Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              color: fg.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: player.isLoading
                ? const CupertinoActivityIndicator(radius: 11)
                : Icon(
                    player.isPlaying
                        ? CupertinoIcons.pause_fill
                        : CupertinoIcons.play_fill,
                    size: 30,
                    color: fg,
                  ),
          ),
        ),
        CupertinoButton(
          padding: EdgeInsets.zero,
          pressedOpacity: 0.4,
          onPressed: player.next,
          child: Icon(CupertinoIcons.forward_fill, size: 30, color: fg),
        ),
        CupertinoButton(
          padding: EdgeInsets.zero,
          pressedOpacity: 0.4,
          onPressed: player.cycleRepeat,
          child: Icon(
            player.repeatMode == RepeatMode.one
                ? CupertinoIcons.repeat_1
                : CupertinoIcons.repeat,
            size: 22,
            color: player.repeatMode == RepeatMode.off
                ? fg.withValues(alpha: 0.55)
                : active,
          ),
        ),
      ],
    );
  }
}

class _VolumeSlider extends StatelessWidget {
  const _VolumeSlider({required this.player});

  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    final fg = AppleColors.secondaryLabelOf(context);
    return Row(
      children: [
        Icon(
          CupertinoIcons.speaker_fill,
          size: 14,
          color: fg.withValues(alpha: 0.7),
        ),
        Expanded(
          child: AriaSlider(
            value: player.volume,
            onChanged: player.setVolume,
            activeColor: fg,
            thumbColor: AppleColors.labelOf(context),
          ),
        ),
        Icon(
          CupertinoIcons.speaker_3_fill,
          size: 18,
          color: fg.withValues(alpha: 0.7),
        ),
      ],
    );
  }
}

class _BottomActions extends StatelessWidget {
  const _BottomActions({required this.song});

  final Song song;

  @override
  Widget build(BuildContext context) {
    final fg = AppleColors.secondaryLabelOf(context);
    final player = context.watch<PlayerController>();

    // The label doubles as the readout, so an active speed or a running timer is
    // visible without opening the sheet.
    final speed = player.playbackSpeed;
    final remaining = player.sleepRemaining;
    final sleepLabel = player.sleepAtTrackEnd
        ? 'Track end'
        : remaining == null
        ? 'Sleep'
        : countdownLabel(remaining);

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _Action(
          icon: CupertinoIcons.quote_bubble,
          label: 'Lyrics',
          color: fg,
          onTap: () => Navigator.of(
            context,
            rootNavigator: true,
          ).push(LyricsScreen.route(song)),
        ),
        _Action(
          icon: CupertinoIcons.speedometer,
          label: speedLabel(speed),
          color: (speed - 1).abs() < 0.001 ? fg : AppleColors.brandOf(context),
          onTap: () => showPlaybackOptions(context),
        ),
        _Action(
          icon: player.sleepArmed
              ? CupertinoIcons.moon_fill
              : CupertinoIcons.moon,
          label: sleepLabel,
          color: player.sleepArmed ? AppleColors.brandOf(context) : fg,
          onTap: () => showPlaybackOptions(context),
        ),
      ],
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: EdgeInsets.zero,
      pressedOpacity: 0.5,
      onPressed: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(height: 4),
          SizedBox(
            width: 110,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: AppleText.caption2(context).copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _QueueView extends StatelessWidget {
  const _QueueView({super.key, required this.player, required this.onClose});

  final PlayerController player;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final order = player.order;

    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
            child: Row(
              children: [
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(44, 44),
                  onPressed: onClose,
                  child: Icon(
                    CupertinoIcons.chevron_down,
                    size: 22,
                    color: AppleColors.labelOf(context),
                  ),
                ),
                Expanded(
                  child: Text(
                    player.sourceLabel?.toUpperCase() ?? 'UP NEXT',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppleText.caption(
                      context,
                    ).copyWith(letterSpacing: 0.7, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 44),
              ],
            ),
          ),
          const Hairline(),
          Expanded(
            child: order.isEmpty
                ? const StateMessage(
                    icon: CupertinoIcons.list_bullet,
                    title: 'Queue is empty',
                  )
                : ListView.builder(
                    padding: const EdgeInsets.only(top: 6, bottom: 20),
                    itemCount: order.length,
                    itemBuilder: (context, i) {
                      final song = order[i];
                      final current = player.currentIndex == i;
                      return Dismissible(
                        key: ValueKey('${song.id}-$i'),
                        direction: DismissDirection.endToStart,
                        background: Container(
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.only(right: 24),
                          color: AppleColors.brandOf(context),
                          child: const Icon(
                            CupertinoIcons.delete,
                            color: Color(0xFFFFFFFF),
                          ),
                        ),
                        onDismissed: (_) => player.removeAt(i),
                        child: TrackRow(
                          song: song,
                          isCurrent: current,
                          trailing: current
                              ? Icon(
                                  CupertinoIcons.speaker_2_fill,
                                  size: 16,
                                  color: AppleColors.brandOf(context),
                                )
                              : null,
                          onTap: () => player.playSong(song, queue: order),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
