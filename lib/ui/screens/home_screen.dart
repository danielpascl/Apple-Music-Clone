import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/collection.dart';
import '../../models/home_feed.dart';
import '../../models/song.dart';
import '../../services/app_settings.dart';
import '../../services/library_store.dart';
import '../../services/taste_profile.dart';
import '../../services/yt_music_api.dart';
import '../../services/player_controller.dart';
import '../../services/search_router.dart';
import '../apple_theme.dart';
import '../nav.dart';
import '../widgets/artwork.dart';
import '../widgets/shelves.dart';
import '../widgets/track_row.dart';
import '../widgets/wordmark.dart';
import 'now_playing.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.onOpenSearch, this.onOpenLibrary});

  final VoidCallback? onOpenSearch;
  final VoidCallback? onOpenLibrary;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  late Future<HomeFeed> _feed;
  String? _region;
  HomeFeed? _resolved;
  DateTime? _loadedAt;

  /// Shelf contents re-derived after a track change, so the chart and Made For
  /// You artwork follows whatever is playing. Null means "use the feed as-is".
  HomeFeed? _rotated;
  PlayerController? _player;
  String? _trackId;

  /// Charts are republished on their own schedule, so a feed that has been
  /// sitting around for a while is re-fetched when the app comes back to the
  /// foreground instead of waiting for the user to pull down.
  static const _staleAfter = Duration(minutes: 30);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadFeed();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final at = _loadedAt;
    if (at != null && DateTime.now().difference(at) < _staleAfter) return;
    if (!mounted) return;
    setState(() => _loadFeed(refresh: true));
  }

  void _loadFeed({bool refresh = false}) {
    final api = context.read<YtMusicApi>();
    final future = api.getHomeFeed(refresh: refresh);
    _feed = future;
    _rotated = null;
    future
        .then((feed) {
          if (!mounted) return;
          setState(() {
            _resolved = feed;
            _loadedAt = DateTime.now();
          });
        })
        .catchError((_) {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A market switch invalidates everything on this tab.
    final region = context.watch<AppSettings>().region;
    if (_region == null) {
      _region = region;
    } else if (_region != region) {
      _region = region;
      _loadFeed();
    }
    final player = context.read<PlayerController>();
    if (!identical(player, _player)) {
      _player?.removeListener(_onTrackChanged);
      _player = player..addListener(_onTrackChanged);
      _trackId = player.current?.id;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _player?.removeListener(_onTrackChanged);
    super.dispose();
  }

  /// Each new track redraws the chart and Made For You shelves from the latest
  /// resolved artwork, so the tiles never sit on the cover of a song that is no
  /// longer on top. Synchronous, so it costs nothing beyond a rebuild.
  void _onTrackChanged() {
    final id = _player?.current?.id;
    if (id == _trackId) return;
    _trackId = id;
    final base = _resolved;
    if (!mounted || base == null) return;

    final api = context.read<YtMusicApi>();
    setState(() {
      _rotated = HomeFeed(
        trending: base.trending,
        charts: api.getSongCharts(),
        playlists: api.getMadeForYou(),
        albums: base.albums,
        stations: base.stations,
        forYou: base.forYou,
      );
    });
  }

  Future<void> _reload() async {
    setState(() => _loadFeed(refresh: true));
    await _feed.catchError((_) => const HomeFeed());
  }

  void _playSong(Song song, List<Song> queue) {
    context.read<PlayerController>().playSong(song, queue: queue);
    openNowPlaying(context);
  }

  void _openCollection(Collection collection) {
    // A card opens the preview page first, so the next screen says which songs
    // are inside instead of starting audio on an unknown album.
    openCollection(context, collection);
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: AppleColors.backgroundOf(context),
      child: CustomScrollView(
        slivers: [
          CupertinoSliverNavigationBar(
            largeTitle: const Wordmark(height: 26),
            backgroundColor: AppleColors.backgroundOf(
              context,
            ).withValues(alpha: 0.78),
            border: Border(
              bottom: BorderSide(
                color: AppleColors.separatorOf(context).withValues(alpha: 0.36),
                width: 0.35,
              ),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(34, 34),
                  pressedOpacity: 0.4,
                  onPressed: widget.onOpenSearch,
                  child: Icon(
                    CupertinoIcons.search,
                    size: 22,
                    color: AppleColors.brandOf(context),
                  ),
                ),
                const SizedBox(width: 6),
                _ProfileDot(onOpenLibrary: widget.onOpenLibrary),
              ],
            ),
          ),
          CupertinoSliverRefreshControl(onRefresh: _reload),
          SliverToBoxAdapter(
            child: FutureBuilder<HomeFeed>(
              future: _feed,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 120),
                    child: Center(
                      child: CupertinoActivityIndicator(radius: 12),
                    ),
                  );
                }
                if (snapshot.hasError || !snapshot.hasData) {
                  return StateMessage(
                    icon: CupertinoIcons.wifi_exclamationmark,
                    title: 'Can\'t reach the catalogue',
                    message: 'Check your connection and pull to try again.',
                    onRetry: _reload,
                  );
                }
                final feed = _rotated ?? snapshot.data!;
                if (feed.isEmpty) {
                  return StateMessage(
                    icon: CupertinoIcons.music_note_list,
                    title: 'Nothing to show yet',
                    message: 'Pull to refresh.',
                    onRetry: _reload,
                  );
                }
                return _HomeBody(
                  feed: feed,
                  onPlaySong: _playSong,
                  onOpenCollection: _openCollection,
                );
              },
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(height: context.overlayInset + 24),
          ),
        ],
      ),
    );
  }
}

class _HomeBody extends StatelessWidget {
  const _HomeBody({
    required this.feed,
    required this.onPlaySong,
    required this.onOpenCollection,
  });

  final HomeFeed feed;
  final void Function(Song, List<Song>) onPlaySong;
  final void Function(Collection) onOpenCollection;

  @override
  Widget build(BuildContext context) {
    final highlights = feed.highlights;
    final library = context.watch<LibraryStore>();
    // Imported playlists and hand-built albums live in the library, but Home is
    // where the listener looks first, so they are mirrored here instead of
    // being buried under the Library tab.
    final saved = <Collection>[...library.imports, ...library.albums];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (highlights.isNotEmpty)
          SizedBox(
            height: 268,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              itemCount: highlights.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (context, i) => FeatureCard(
                collection: highlights[i],
                width: 240,
                onTap: () => onOpenCollection(highlights[i]),
              ),
            ),
          ),
        if (saved.isNotEmpty)
          CollectionShelf(
            title: 'From Your Library',
            items: saved,
            onTap: onOpenCollection,
          ),
        if (feed.forYou.isNotEmpty)
          CollectionShelf(
            title: 'For You',
            items: feed.forYou,
            onTap: onOpenCollection,
          ),
        CollectionShelf(
          title: 'Top Charts',
          items: feed.charts,
          onTap: onOpenCollection,
        ),
        CollectionShelf(
          title: 'Made For You',
          items: feed.playlists,
          onTap: onOpenCollection,
        ),
        if (feed.trending.isNotEmpty) ...[
          const ShelfHeader(title: 'Trending Now'),
          Column(
            children: [
              for (var i = 0; i < feed.trending.take(6).length; i++)
                TrackRow(
                  song: feed.trending[i],
                  index: i + 1,
                  showArt: false,
                  onTap: () => onPlaySong(feed.trending[i], feed.trending),
                ),
            ],
          ),
        ],
        if (feed.stations.isNotEmpty)
          CollectionShelf(
            title: 'Stations',
            items: feed.stations,
            onTap: onOpenCollection,
          ),
        const SizedBox(height: 12),
      ],
    );
  }
}

class _ProfileDot extends StatelessWidget {
  const _ProfileDot({this.onOpenLibrary});

  final VoidCallback? onOpenLibrary;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _showProfile(context, onOpenLibrary),
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppleColors.brandOf(context),
              AppleColors.brandOf(context).withValues(alpha: 0.65),
            ],
          ),
        ),
        alignment: Alignment.center,
        child: const Icon(
          CupertinoIcons.person_fill,
          size: 16,
          color: Color(0xFFFFFFFF),
        ),
      ),
    );
  }
}

/// The profile sheet is built from what is stored on this device: favourites
/// and recents. There is no account, because Aria plays from YouTube without
/// signing in, and YouTube never exposes watch history publicly.
void _showProfile(BuildContext context, VoidCallback? onOpenLibrary) {
  showCupertinoModalPopup<void>(
    context: context,
    builder: (sheetContext) => _ProfileSheet(
      onOpenLibrary: onOpenLibrary == null
          ? null
          : () {
              Navigator.of(sheetContext).pop();
              onOpenLibrary();
            },
    ),
  );
}

class _ProfileSheet extends StatelessWidget {
  const _ProfileSheet({this.onOpenLibrary});

  final VoidCallback? onOpenLibrary;

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryStore>();
    final profile = TasteProfile.from(
      favourites: library.favourites,
      recents: library.recents,
    );

    return Container(
      decoration: BoxDecoration(
        color: AppleColors.groupedElevatedOf(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          AppleColors.brandOf(context),
                          AppleColors.brandOf(context).withValues(alpha: 0.65),
                        ],
                      ),
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      CupertinoIcons.person_fill,
                      size: 26,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('This Device', style: AppleText.title3(context)),
                        const SizedBox(height: 2),
                        Text(
                          'Listening profile, stored locally',
                          style: AppleText.footnote(context),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  _StatTile(
                    value: '${library.favourites.length}',
                    label: 'Favourites',
                    icon: CupertinoIcons.heart_fill,
                  ),
                  const SizedBox(width: 10),
                  _StatTile(
                    value: '${library.recents.length}',
                    label: 'Recently Played',
                    icon: CupertinoIcons.clock_fill,
                  ),
                  const SizedBox(width: 10),
                  _StatTile(
                    value: '${library.albums.length}',
                    label: 'Albums',
                    icon: CupertinoIcons.rectangle_stack_fill,
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text('Top Artists', style: AppleText.headline(context)),
              const SizedBox(height: 8),
              if (profile.artists.isEmpty)
                Text(
                  'Play a few songs and your top artists show up here.',
                  style: AppleText.footnote(context),
                )
              else
                for (var i = 0; i < profile.artists.length; i++)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      final router = context.read<SearchRouter>();
                      Navigator.of(context).pop();
                      router.searchFor(profile.artists[i]);
                    },
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 20,
                            child: Text(
                              '${i + 1}',
                              style: AppleText.footnote(context).copyWith(
                                color: AppleColors.tertiaryLabelOf(context),
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              profile.artists[i],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppleText.body(context),
                            ),
                          ),
                          Icon(
                            CupertinoIcons.search,
                            size: 15,
                            color: AppleColors.tertiaryLabelOf(context),
                          ),
                        ],
                      ),
                    ),
                  ),
              const SizedBox(height: 6),
              Text(
                'Aria plays through YouTube without an account, and YouTube '
                'does not expose watch history. Everything above lives on '
                'this phone only.',
                style: AppleText.caption(context).copyWith(height: 1.4),
              ),
              if (onOpenLibrary != null) ...[
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: CupertinoButton.filled(
                    borderRadius: BorderRadius.circular(12),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    onPressed: onOpenLibrary,
                    child: const Text('Open Library'),
                  ),
                ),
              ],
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: CupertinoButton(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(
                    'Done',
                    style: AppleText.body(context).copyWith(
                      color: AppleColors.brandOf(context),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.value,
    required this.label,
    required this.icon,
  });

  final String value;
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        decoration: BoxDecoration(
          color: AppleColors.fillOf(context),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Column(
          children: [
            Icon(icon, size: 16, color: AppleColors.brandOf(context)),
            const SizedBox(height: 6),
            Text(value, style: AppleText.title3(context)),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppleText.caption2(context),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shared "big header" used by New and detail screens.
class ArtworkHeader extends StatelessWidget {
  const ArtworkHeader({
    super.key,
    required this.title,
    required this.subtitle,
    required this.imageUrl,
    this.caption,
    this.accent,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final String imageUrl;
  final String? caption;
  final Color? accent;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final tint = accent ?? AppleColors.groupedOf(context);

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 92, 20, 22),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            tint.withValues(alpha: 0.85),
            AppleColors.backgroundOf(context),
          ],
        ),
      ),
      child: Column(
        children: [
          AlbumArt(imageUrl: imageUrl, size: 210, radius: 14, shadow: true),
          const SizedBox(height: 18),
          Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppleText.title(context),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppleText.subhead(context).copyWith(
              color: AppleColors.labelOf(context).withValues(alpha: 0.72),
            ),
          ),
          if (caption != null) ...[
            const SizedBox(height: 4),
            Text(caption!, style: AppleText.caption(context)),
          ],
          if (trailing != null) ...[const SizedBox(height: 14), trailing!],
        ],
      ),
    );
  }
}
