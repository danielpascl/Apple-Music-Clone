import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/collection.dart';
import '../../models/podcast.dart';
import '../../models/song.dart';
import '../../services/library_store.dart';
import '../../services/player_controller.dart';
import '../../services/yt_music_api.dart';
import '../apple_theme.dart';
import '../nav.dart';
import '../widgets/album_picker.dart';
import '../widgets/artwork.dart';
import '../widgets/download_button.dart';
import '../widgets/episode_row.dart';
import '../widgets/shelves.dart';
import 'now_playing.dart';

/// A podcast channel (`UC…`): banner, avatar, subscriber count and the episodes
/// it most recently published.
class PodcastChannelScreen extends StatefulWidget {
  const PodcastChannelScreen({super.key, required this.id, this.title});

  final String id;

  /// Name from the card that opened the screen, shown until the fetch lands.
  final String? title;

  @override
  State<PodcastChannelScreen> createState() => _PodcastChannelScreenState();
}

class _PodcastChannelScreenState extends State<PodcastChannelScreen> {
  PodcastChannel? _channel;
  bool _loading = true;
  String? _error;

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
      final channel = await context.read<YtMusicApi>().getPodcastChannel(
        widget.id,
      );
      if (!mounted) return;
      setState(() {
        // A channel with a name but nothing published would render as a blank
        // page, which reads as a failure the user should be able to retry.
        _channel = channel != null && !channel.isEmpty ? channel : null;
        _loading = false;
        _error = _channel == null ? 'Couldn\'t load this podcast.' : null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _channel = null;
        _loading = false;
        _error = 'Couldn\'t load this podcast.';
      });
    }
  }

  void _play(List<PodcastEpisode> episodes, {bool shuffled = false}) {
    final songs = episodes.map((e) => e.song).toList();
    if (songs.isEmpty) return;
    final queue = List<Song>.of(songs);
    final first = shuffled ? (queue..shuffle()).first : queue.first;
    context.read<PlayerController>().playSong(
      first,
      queue: queue,
      label: _channel?.name,
      shuffle: shuffled ? true : null,
    );
    openNowPlaying(context);
  }

  @override
  Widget build(BuildContext context) {
    final channel = _channel;
    final name = channel?.name ?? widget.title ?? 'Podcast';

    return CupertinoPageScaffold(
      backgroundColor: AppleColors.backgroundOf(context),
      child: CustomScrollView(
        key: const ValueKey('podcast-channel-scroll'),
        slivers: [
          CupertinoSliverNavigationBar(
            backgroundColor: AppleColors.backgroundOf(context),
            border: null,
            previousPageTitle: 'Back',
            largeTitle: Text(name),
          ),
          if (_loading && channel == null)
            const SliverFillRemaining(
              child: Center(child: CupertinoActivityIndicator(radius: 12)),
            )
          else if (_error != null && channel == null)
            SliverFillRemaining(
              child: StateMessage(
                icon: CupertinoIcons.wifi_exclamationmark,
                title: _error!,
                onRetry: _load,
              ),
            )
          else if (channel != null) ...[
            SliverToBoxAdapter(
              child: _ChannelHeader(
                channel: channel,
                onPlay: channel.episodes.isEmpty
                    ? null
                    : () => _play(channel.episodes),
                onShuffle: channel.episodes.isEmpty
                    ? null
                    : () => _play(channel.episodes, shuffled: true),
              ),
            ),
            if (channel.episodes.isNotEmpty) ...[
              const SliverToBoxAdapter(
                child: ShelfHeader(title: 'Latest episodes'),
              ),
              SliverList.builder(
                itemCount: channel.episodes.length,
                itemBuilder: (context, i) => EpisodeRow(
                  episode: channel.episodes[i],
                  isCurrent: context.watch<PlayerController>().isCurrent(
                    channel.episodes[i].song,
                  ),
                  onTap: () => _play(
                    channel.episodes.sublist(i) +
                        channel.episodes.sublist(0, i),
                  ),
                  onMore: () =>
                      _episodeActions(channel.episodes[i], channel.episodes),
                ),
              ),
            ],
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CollectionShelf(
                    title: 'Podcasts',
                    items: channel.shows,
                    onTap: (c) => openCollection(context, c),
                  ),
                  CollectionShelf(
                    title: 'Playlists',
                    items: channel.playlists,
                    onTap: (c) => openCollection(context, c),
                  ),
                  SizedBox(height: context.overlayInset + 24),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _episodeActions(PodcastEpisode episode, List<PodcastEpisode> all) {
    final library = context.read<LibraryStore>();
    final player = context.read<PlayerController>();
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetContext) => CupertinoActionSheet(
        title: Text(
          episode.song.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        message: Text(
          episode.date.isEmpty ? 'Episode' : episode.date,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              library.toggleFavourite(episode.song);
            },
            child: Text(
              library.isFavourite(episode.song)
                  ? 'Remove from Favourites'
                  : 'Add to Favourites',
            ),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              showAddToAlbum(context, episode.song);
            },
            child: const Text('Add to Album…'),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              player.enqueue(episode.song, nextUp: true);
            },
            child: const Text('Play Next'),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              _play(all);
            },
            child: const Text('Play Now'),
          ),
          ...downloadActions(
            context: context,
            song: episode.song,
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

class _ChannelHeader extends StatelessWidget {
  const _ChannelHeader({required this.channel, this.onPlay, this.onShuffle});

  final PodcastChannel channel;
  final VoidCallback? onPlay;
  final VoidCallback? onShuffle;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final banner = channel.bannerUrl.isNotEmpty
        ? channel.bannerUrl
        : channel.avatarUrl;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (banner.isNotEmpty)
            WideArt(imageUrl: banner, width: width - 40, radius: 12),
          if (banner.isNotEmpty) const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ArtistAvatar(imageUrl: channel.avatarUrl, size: 64),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      channel.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppleText.title3(context),
                    ),
                    if (channel.subscribers.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        '${channel.subscribers} subscribers',
                        style: AppleText.footnote(context),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (onPlay != null) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                _RoundAction(
                  icon: CupertinoIcons.shuffle,
                  label: 'Shuffle',
                  onTap: onShuffle!,
                ),
                const SizedBox(width: 12),
                Expanded(child: _PlayPill(onTap: onPlay!)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// A podcast series (`MPSPPL…`).
class PodcastShowScreen extends StatefulWidget {
  const PodcastShowScreen({super.key, required this.id, this.title});

  final String id;
  final String? title;

  @override
  State<PodcastShowScreen> createState() => _PodcastShowScreenState();
}

class _PodcastShowScreenState extends State<PodcastShowScreen> {
  PodcastShow? _show;
  bool _loading = true;
  String? _error;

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
      final show = await context.read<YtMusicApi>().getPodcastShow(widget.id);
      if (!mounted) return;
      setState(() {
        _show = show != null && show.episodes.isNotEmpty ? show : null;
        _loading = false;
        _error = _show == null ? 'Couldn\'t load this show.' : null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _show = null;
        _loading = false;
        _error = 'Couldn\'t load this show.';
      });
    }
  }

  void _play(List<PodcastEpisode> episodes, {bool shuffled = false}) {
    final songs = episodes.map((e) => e.song).toList();
    if (songs.isEmpty) return;
    final queue = List<Song>.of(songs);
    final first = shuffled ? (queue..shuffle()).first : queue.first;
    context.read<PlayerController>().playSong(
      first,
      queue: queue,
      label: _show?.title,
      shuffle: shuffled ? true : null,
    );
    openNowPlaying(context);
  }

  @override
  Widget build(BuildContext context) {
    final show = _show;
    final title = show?.title ?? widget.title ?? 'Podcast';
    final episodes = show == null
        ? const <PodcastEpisode>[]
        : show.episodes.map((e) => e.withShow(show.title)).toList();

    return CupertinoPageScaffold(
      backgroundColor: AppleColors.backgroundOf(context),
      child: CustomScrollView(
        key: const ValueKey('podcast-show-scroll'),
        slivers: [
          CupertinoSliverNavigationBar(
            backgroundColor: AppleColors.backgroundOf(context),
            border: null,
            previousPageTitle: 'Back',
            largeTitle: Text(title),
          ),
          if (_loading && show == null)
            const SliverFillRemaining(
              child: Center(child: CupertinoActivityIndicator(radius: 12)),
            )
          else if (_error != null && show == null)
            SliverFillRemaining(
              child: StateMessage(
                icon: CupertinoIcons.wifi_exclamationmark,
                title: _error!,
                onRetry: _load,
              ),
            )
          else if (show != null) ...[
            SliverToBoxAdapter(
              child: _ShowHeader(
                show: show,
                episodeCount: episodes.length,
                onPlay: () => _play(episodes),
                onShuffle: () => _play(episodes, shuffled: true),
              ),
            ),
            SliverToBoxAdapter(
              child: ShelfHeader(
                title: 'Episodes',
                subtitle: show.description.isEmpty ? null : show.description,
              ),
            ),
            SliverList.builder(
              itemCount: episodes.length,
              itemBuilder: (context, i) => EpisodeRow(
                episode: episodes[i],
                isCurrent: context.watch<PlayerController>().isCurrent(
                  episodes[i].song,
                ),
                onTap: () =>
                    _play(episodes.sublist(i) + episodes.sublist(0, i)),
                onMore: () => _episodeActions(episodes[i], episodes),
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(height: context.overlayInset + 24),
            ),
          ],
        ],
      ),
    );
  }

  void _episodeActions(PodcastEpisode episode, List<PodcastEpisode> all) {
    final library = context.read<LibraryStore>();
    final player = context.read<PlayerController>();
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetContext) => CupertinoActionSheet(
        title: Text(
          episode.song.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        message: Text(
          episode.date.isEmpty ? 'Episode' : episode.date,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              library.toggleFavourite(episode.song);
            },
            child: Text(
              library.isFavourite(episode.song)
                  ? 'Remove from Favourites'
                  : 'Add to Favourites',
            ),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              showAddToAlbum(context, episode.song);
            },
            child: const Text('Add to Album…'),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              player.enqueue(episode.song, nextUp: true);
            },
            child: const Text('Play Next'),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              _play(all);
            },
            child: const Text('Play Now'),
          ),
          ...downloadActions(
            context: context,
            song: episode.song,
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

class _ShowHeader extends StatelessWidget {
  const _ShowHeader({
    required this.show,
    required this.episodeCount,
    required this.onPlay,
    required this.onShuffle,
  });

  final PodcastShow show;
  final int episodeCount;
  final VoidCallback onPlay;
  final VoidCallback onShuffle;

  @override
  Widget build(BuildContext context) {
    return ArtworkBackdrop(
      imageUrl: show.imageUrl,
      tintAlpha: context.isDark ? 0.45 : 0.3,
      fadeToBackground: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: AlbumArt(
                imageUrl: show.imageUrl,
                size: 196,
                radius: 12,
                shadow: true,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              show.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppleText.title2(
                context,
              ).copyWith(fontSize: 24, letterSpacing: 0.2),
            ),
            if (show.displayAuthor.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                show.displayAuthor,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppleText.subhead(context).copyWith(
                  color: AppleColors.brandOf(context),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
            if (show.description.isNotEmpty) ...[
              const SizedBox(height: 8),
              _Description(text: show.description),
            ],
            const SizedBox(height: 6),
            Text(
              episodeCount == 1 ? '1 episode' : '$episodeCount episodes',
              style: AppleText.footnote(context),
            ),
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
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Show notes run long, so they are clamped until the user asks for more.
class _Description extends StatefulWidget {
  const _Description({required this.text});

  final String text;

  @override
  State<_Description> createState() => _DescriptionState();
}

class _DescriptionState extends State<_Description> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _expanded = !_expanded),
      child: Text(
        widget.text,
        maxLines: _expanded ? null : 3,
        overflow: _expanded ? null : TextOverflow.ellipsis,
        style: AppleText.footnote(context).copyWith(height: 1.35),
      ),
    );
  }
}

class _RoundAction extends StatelessWidget {
  const _RoundAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => CupertinoButton(
    padding: EdgeInsets.zero,
    minimumSize: const Size(46, 46),
    pressedOpacity: 0.5,
    onPressed: onTap,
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

/// Routed to from [openCollection] so every podcast card lands on the right
/// screen without each caller having to know about the two id prefixes.
Future<void> openPodcast(BuildContext context, Collection collection) {
  final id = collection.id.startsWith('podcast:')
      ? collection.id.substring('podcast:'.length)
      : collection.id;
  return Navigator.of(context).push(
    CupertinoPageRoute<void>(
      builder: (_) => id.startsWith('MPSPPL')
          ? PodcastShowScreen(id: id, title: collection.title)
          : PodcastChannelScreen(id: id, title: collection.title),
    ),
  );
}
