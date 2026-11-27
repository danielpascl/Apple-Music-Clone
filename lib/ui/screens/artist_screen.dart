import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/artist.dart';
import '../../models/collection.dart';
import '../../models/song.dart';
import '../../services/library_store.dart';
import '../../services/player_controller.dart';
import '../../services/yt_music_api.dart';
import '../apple_theme.dart';
import '../nav.dart';
import '../widgets/album_picker.dart';
import '../widgets/aria_dialog.dart';
import '../widgets/artwork.dart';
import '../widgets/download_button.dart';
import '../widgets/shelves.dart';
import '../widgets/track_row.dart';
import 'now_playing.dart';
import 'shelf_grid_screen.dart';

final _random = Random();

class ArtistScreen extends StatefulWidget {
  const ArtistScreen({super.key, required this.artist});

  final Artist artist;

  @override
  State<ArtistScreen> createState() => _ArtistScreenState();
}

class _ArtistScreenState extends State<ArtistScreen> {
  ArtistPage? _page;
  bool _loading = true;
  String? _error;
  bool _mixing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await context.read<YtMusicApi>().getArtist(widget.artist.id);
      if (!mounted) return;
      setState(() {
        // A page holding nothing but an avatar would render as an empty screen,
        // so treat it as a failure the user can retry instead.
        _page = page != null && !page.isEmpty ? page : null;
        _error = _page == null ? 'Couldn\'t load this artist.' : null;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _page = null;
        _error = 'Couldn\'t load this artist.';
        _loading = false;
      });
    }
  }

  Artist get _artist => _page?.artist ?? widget.artist;

  List<Song> get _queue => _page?.playableSongs ?? const [];

  void _play(Song song, List<Song> queue) {
    context.read<PlayerController>().playMix(
      song,
      source: queue,
      label: _artist.name,
    );
    openNowPlaying(context);
  }

  void _playAll() {
    final queue = _queue;
    if (queue.isEmpty) return;
    // The artist's play button is a request for the discography, not a mix.
    context.read<PlayerController>().playSong(
      queue.first,
      queue: queue,
      label: _artist.name,
    );
    openNowPlaying(context);
  }

  void _shuffleAll() {
    final queue = _queue;
    if (queue.isEmpty) return;
    // One call so shuffle is applied *before* the queue is loaded.
    context.read<PlayerController>().playSong(
      queue[_random.nextInt(queue.length)],
      queue: queue,
      label: _artist.name,
      shuffle: true,
    );
    openNowPlaying(context);
  }

  Future<void> _startMix() async {
    final playlistId = _page?.radioPlaylistId ?? '';
    if (playlistId.isEmpty || _mixing) return;
    setState(() => _mixing = true);
    try {
      final songs = await context.read<YtMusicApi>().artistRadio(playlistId);
      if (!mounted) return;
      setState(() => _mixing = false);
      if (songs.isEmpty) {
        _toast('No mix available for this artist.');
        return;
      }
      context.read<PlayerController>().playSong(
        songs.first,
        queue: songs,
        label: '${_artist.name} Mix',
      );
      openNowPlaying(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => _mixing = false);
      _toast('Couldn\'t start the mix.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    final artist = _artist;

    return CupertinoPageScaffold(
      backgroundColor: AppleColors.backgroundOf(context),
      child: CustomScrollView(
        slivers: [
          CupertinoSliverNavigationBar(
            backgroundColor: AppleColors.backgroundOf(context),
            border: null,
            previousPageTitle: 'Back',
            largeTitle: Text(artist.name),
          ),
          if (_loading && page == null)
            const SliverFillRemaining(
              child: Center(child: CupertinoActivityIndicator(radius: 12)),
            )
          else if (_error != null && page == null)
            SliverFillRemaining(
              child: StateMessage(
                icon: CupertinoIcons.wifi_exclamationmark,
                title: _error!,
                onRetry: _load,
              ),
            )
          else ...[
            SliverToBoxAdapter(
              child: _Hero(
                artist: artist,
                onPlay: _playAll,
                onShuffle: _shuffleAll,
                onMix: (page?.radioPlaylistId ?? '').isEmpty ? null : _startMix,
              ),
            ),
            if (page != null && page.bio.isNotEmpty)
              SliverToBoxAdapter(child: _Bio(text: page.bio)),
            if (page != null)
              for (final section in page.sections)
                SliverToBoxAdapter(child: _section(section)),
            SliverToBoxAdapter(
              child: SizedBox(height: context.overlayInset + 24),
            ),
          ],
        ],
      ),
    );
  }

  /// One shelf, rendered by whichever kind of item it holds. A section never
  /// mixes kinds, so the shape of its contents picks the widget.
  Widget _section(ArtistSection section) {
    if (section.isEmpty) return const SizedBox.shrink();
    final onSeeAll = _seeAllFor(section);

    if (section.songs.isNotEmpty) {
      final songs = section.songs.take(5).toList();
      final player = context.watch<PlayerController>();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ShelfHeader(title: section.title, onSeeAll: onSeeAll),
          for (var i = 0; i < songs.length; i++)
            TrackRow(
              song: songs[i],
              index: i + 1,
              showArt: false,
              isCurrent: player.isCurrent(songs[i]),
              trailing: DownloadBadge(song: songs[i]),
              onTap: () => _play(songs[i], section.songs),
              onMore: () => _actions(songs[i], section.songs),
            ),
        ],
      );
    }

    if (section.videos.isNotEmpty) {
      return _VideoShelf(
        title: section.title,
        videos: section.videos,
        onSeeAll: onSeeAll,
        onTap: (video) => _play(video, section.videos),
      );
    }

    if (section.collections.isNotEmpty) {
      return CollectionShelf(
        title: section.title,
        items: section.collections,
        onSeeAll: onSeeAll,
        onTap: (collection) => openCollection(context, collection),
      );
    }

    return ArtistShelf(
      title: section.title,
      artists: section.artists,
      onTap: (related) => openArtist(context, related),
    );
  }

  /// Routes a shelf's "See All" to the page that can actually list it.
  ///
  /// Discography shelves resolve to a release grid; everything else the parser
  /// keeps is a `VL…` playlist.
  VoidCallback? _seeAllFor(ArtistSection section) {
    if (!section.hasSeeAll) return null;
    final id = section.seeAllId;

    if (id.startsWith('MPADU')) {
      final api = context.read<YtMusicApi>();
      final params = section.seeAllParams;
      return () => Navigator.of(context).push(
        CupertinoPageRoute<void>(
          builder: (_) => ShelfGridScreen(
            title: section.title,
            load: () => api.getArtistShelf(id, params: params),
          ),
        ),
      );
    }

    if (id.startsWith('VL')) {
      final isVideo = section.videos.isNotEmpty;
      final collection = Collection(
        id: id,
        title: section.title,
        kind: isVideo ? CollectionKind.video : CollectionKind.playlist,
        imageUrl: isVideo ? section.videos.first.imageUrl : '',
      );
      return () => openCollection(context, collection);
    }

    return null;
  }

  void _toast(String message) {
    showCupertinoDialog<void>(
      context: context,
      builder: (_) => AriaDialog<void>(
        title: message,
        actions: const [AriaDialogAction(label: 'OK')],
      ),
    );
  }

  void _actions(Song song, List<Song> queue) {
    final library = context.read<LibraryStore>();
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetContext) => CupertinoActionSheet(
        title: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              library.toggleFavourite(song);
            },
            child: Text(
              library.isFavourite(song)
                  ? 'Remove from Favourites'
                  : 'Add to Favourites',
            ),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              showAddToAlbum(context, song);
            },
            child: const Text('Add to Album…'),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              _play(song, queue);
            },
            child: const Text('Play Now'),
          ),
          ...downloadActions(
            context: context,
            song: song,
            dismiss: () => Navigator.of(sheetContext).pop(),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.of(sheetContext).pop(),
          child: const Text('Cancel'),
        ),
      ),
    );
  }
}

/// Full-bleed 16:9 hero, the artist name, its audience counts and the three
/// primary actions.
class _Hero extends StatelessWidget {
  const _Hero({
    required this.artist,
    required this.onPlay,
    required this.onShuffle,
    required this.onMix,
  });

  final Artist artist;
  final VoidCallback onPlay;
  final VoidCallback onShuffle;
  final VoidCallback? onMix;

  @override
  Widget build(BuildContext context) {
    final counts = [
      if (artist.subscriberText.isNotEmpty) artist.subscriberText,
      if (artist.monthlyListeners.isNotEmpty) artist.monthlyListeners,
    ].join(' · ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Banner(artist: artist),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                artist.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppleText.title2(
                  context,
                ).copyWith(fontSize: 24, letterSpacing: 0.2),
              ),
              if (counts.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  counts,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppleText.subhead(context).copyWith(
                    color: AppleColors.brandOf(context),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  _RoundAction(
                    icon: CupertinoIcons.shuffle,
                    label: 'Shuffle',
                    onTap: onShuffle,
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: _PlayPill(onTap: onPlay)),
                  const SizedBox(width: 12),
                  _RoundAction(
                    icon: CupertinoIcons.dot_radiowaves_left_right,
                    label: 'Mix',
                    onTap: onMix,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The hero image itself: a 16:9 crop that dissolves into the page. Channels
/// without a banner fall back to a blurred, circular avatar.
class _Banner extends StatelessWidget {
  const _Banner({required this.artist});

  final Artist artist;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final bg = AppleColors.backgroundOf(context);
    final hasBanner = artist.bannerUrl.isNotEmpty;
    final hasAvatar = artist.imageUrl.isNotEmpty;

    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (hasBanner)
            WideArt(imageUrl: artist.bannerUrl, width: width, radius: 0)
          else if (hasAvatar)
            ArtworkBackdrop(
              imageUrl: artist.imageUrl,
              blurSigma: 64,
              opacity: 0.9,
              fadeToBackground: true,
            )
          else
            ColoredBox(color: AppleColors.groupedOf(context)),
          if (!hasBanner && hasAvatar)
            Center(
              child: ArtistAvatar(
                imageUrl: artist.imageUrl,
                size: width * 0.34,
              ),
            ),
          // Text never sits on the image, so the scrim only has to melt the
          // bottom edge into the page background.
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    bg.withValues(alpha: 0),
                    bg.withValues(alpha: 0),
                    bg.withValues(alpha: 0.85),
                    bg,
                  ],
                  stops: const [0, 0.62, 0.93, 1],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Horizontally scrolling shelf of 16:9 video cards.
class _VideoShelf extends StatelessWidget {
  const _VideoShelf({
    required this.title,
    required this.videos,
    required this.onTap,
    this.onSeeAll,
  });

  final String title;
  final List<Song> videos;
  final void Function(Song) onTap;
  final VoidCallback? onSeeAll;

  static const _cardWidth = 236.0;

  @override
  Widget build(BuildContext context) {
    if (videos.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ShelfHeader(title: title, onSeeAll: onSeeAll),
        SizedBox(
          height: _cardWidth * 9 / 16 + 52,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: videos.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (context, i) {
              final video = videos[i];
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onTap(video),
                child: SizedBox(
                  width: _cardWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      WideArt(
                        imageUrl: video.imageUrl,
                        width: _cardWidth,
                        radius: 9,
                      ),
                      const SizedBox(height: 7),
                      Text(
                        video.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppleText.footnote(context).copyWith(
                          color: AppleColors.labelOf(context),
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        video.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppleText.caption(
                          context,
                        ).copyWith(height: 1.25),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Circular outline button used either side of the Play pill.
class _RoundAction extends StatelessWidget {
  const _RoundAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size(46, 46),
      pressedOpacity: 0.5,
      onPressed: onTap,
      // The heading already names the artist, so the label is only read out by
      // assistive tech.
      child: Semantics(
        label: label,
        button: true,
        child: Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: AppleColors.fillOf(context),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 20, color: AppleColors.brandOf(context)),
        ),
      ),
    );
  }
}

class _PlayPill extends StatelessWidget {
  const _PlayPill({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = AppleColors.labelOf(context);
    return CupertinoButton(
      padding: EdgeInsets.zero,
      pressedOpacity: 0.6,
      onPressed: onTap,
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: AppleColors.groupedElevatedOf(context),
          borderRadius: BorderRadius.circular(23),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF000000).withValues(alpha: 0.08),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        alignment: Alignment.center,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(CupertinoIcons.play_fill, size: 17, color: foreground),
            const SizedBox(width: 7),
            Text(
              'Play',
              style: AppleText.headline(context).copyWith(color: foreground),
            ),
          ],
        ),
      ),
    );
  }
}

class _Bio extends StatefulWidget {
  const _Bio({required this.text});

  final String text;

  @override
  State<_Bio> createState() => _BioState();
}

class _BioState extends State<_Bio> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.text,
            maxLines: _expanded ? null : 3,
            overflow: _expanded ? null : TextOverflow.ellipsis,
            style: AppleText.footnote(context).copyWith(height: 1.4),
          ),
          const SizedBox(height: 4),
          CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: Size.zero,
            pressedOpacity: 0.5,
            onPressed: () => setState(() => _expanded = !_expanded),
            child: Text(
              _expanded ? 'Less' : 'More',
              style: AppleText.caption(
                context,
              ).copyWith(color: AppleColors.brandOf(context)),
            ),
          ),
        ],
      ),
    );
  }
}
