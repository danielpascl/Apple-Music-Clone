import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/artist.dart';
import '../../models/song.dart';
import '../../services/yt_music_api.dart';
import '../../services/library_store.dart';
import '../../services/player_controller.dart';
import '../apple_theme.dart';
import '../nav.dart';
import '../widgets/album_picker.dart';
import '../widgets/artwork.dart';
import '../widgets/download_button.dart';
import '../widgets/shelves.dart';
import '../widgets/track_row.dart';
import 'now_playing.dart';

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

  void _play(Song song, List<Song> queue) {
    context.read<PlayerController>().playSong(
      song,
      queue: queue,
      label: widget.artist.name,
    );
    openNowPlaying(context);
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    final artist = page?.artist ?? widget.artist;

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
            SliverToBoxAdapter(child: _ArtistHeader(artist: artist)),
            if (page != null) ...[
              SliverToBoxAdapter(
                child: Column(
                  children: [
                    if (page.bio.isNotEmpty) _Bio(text: page.bio),
                    if (page.topSongs.isNotEmpty) ...[
                      const ShelfHeader(title: 'Top Songs'),
                      for (var i = 0; i < page.topSongs.take(5).length; i++)
                        TrackRow(
                          song: page.topSongs[i],
                          index: i + 1,
                          showArt: false,
                          isCurrent: context
                              .watch<PlayerController>()
                              .isCurrent(page.topSongs[i]),
                          trailing: DownloadBadge(song: page.topSongs[i]),
                          onTap: () => _play(page.topSongs[i], page.topSongs),
                          onMore: () =>
                              _actions(page.topSongs[i], page.topSongs),
                        ),
                    ],
                  ],
                ),
              ),
              SliverToBoxAdapter(
                child: CollectionShelf(
                  title: 'Albums',
                  items: page.albums,
                  onTap: (c) => openCollection(context, c),
                ),
              ),
              SliverToBoxAdapter(
                child: CollectionShelf(
                  title: 'Singles & EPs',
                  items: page.singles,
                  onTap: (c) => openCollection(context, c),
                ),
              ),
            ],
            SliverToBoxAdapter(
              child: SizedBox(height: context.overlayInset + 24),
            ),
          ],
        ],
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

class _ArtistHeader extends StatelessWidget {
  const _ArtistHeader({required this.artist});

  final Artist artist;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(
        children: [
          ArtistAvatar(imageUrl: artist.imageUrl, size: 150),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  artist.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: AppleText.title(context),
                ),
              ),
              if (artist.isVerified) ...[
                const SizedBox(width: 6),
                Icon(
                  CupertinoIcons.checkmark_seal_fill,
                  size: 18,
                  color: AppleColors.linkOf(context),
                ),
              ],
            ],
          ),
          if (artist.followers > 0) ...[
            const SizedBox(height: 4),
            Text(
              '${_formatCount(artist.followers)} followers',
              style: AppleText.caption(context),
            ),
          ],
        ],
      ),
    );
  }

  static String _formatCount(int value) {
    if (value >= 1000000) {
      return '${(value / 1000000).toStringAsFixed(1)}M';
    }
    if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}K';
    return '$value';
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
