import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/collection.dart';
import '../../models/song.dart';
import '../../services/collection_sort.dart';
import '../../services/yt_music_api.dart';
import '../../services/library_store.dart';
import '../../services/local_library.dart';
import '../../services/player_controller.dart';
import '../apple_theme.dart';
import '../nav.dart';
import '../widgets/album_picker.dart';
import '../widgets/aria_dialog.dart';
import '../widgets/artwork.dart';
import '../widgets/download_button.dart';
import '../widgets/station_cover.dart';
import '../widgets/track_row.dart';
import '../widgets/track_sort_sheet.dart';
import '../widgets/wordmark.dart';
import 'add_songs_screen.dart';
import 'now_playing.dart';

final _random = Random();

class CollectionScreen extends StatefulWidget {
  const CollectionScreen({super.key, required this.collection});

  final Collection collection;

  @override
  State<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends State<CollectionScreen> {
  Collection? _detail;
  bool _loading = true;
  String? _error;
  Color? _accent;

  /// View state only: sorting and filtering never rewrite the saved list.
  TrackView _view = const TrackView();

  /// True while the user is dragging songs into their own order.
  bool _editing = false;

  /// The whole list: the source's songs with whatever the user added on top.
  ///
  /// A catalogue playlist is read-only at the source, so added songs live in
  /// [LibraryStore] and are stitched on here, newest first.
  List<Song> _allSongs() {
    final detail = _detail;
    if (detail == null) return const <Song>[];
    if (widget.collection.kind != CollectionKind.playlist) return detail.songs;
    final extras = context.read<LibraryStore>().extraSongsFor(
      widget.collection.id,
    );
    if (extras.isEmpty) return detail.songs;
    final own = {for (final song in detail.songs) song.id};
    return [
      for (final song in extras)
        if (!own.contains(song.id)) song,
      ...detail.songs,
    ];
  }

  /// The visible list, after filtering and sorting.
  List<Song> _visibleSongs() {
    final songs = _allSongs();
    if (_editing) return songs;
    return viewOf(songs, sort: _view.sort, query: _view.query);
  }

  @override
  void initState() {
    super.initState();
    _detail = widget.collection.songs.isEmpty ? null : widget.collection;
    _load();
  }

  Future<void> _load() async {
    // User-made albums and imported playlists live in the library store, not on
    // YouTube, and change while the screen is open, so they are always re-read
    // from there.
    if (_isLocal) {
      final album = _isOnDevice
          ? context.read<LocalLibrary>().collectionById(widget.collection.id)
          : context.read<LibraryStore>().albumById(widget.collection.id);
      setState(() {
        _detail = album ?? widget.collection;
        _loading = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final collection = await context.read<YtMusicApi>().getCollection(
        widget.collection,
      );
      if (!mounted) return;
      setState(() {
        // A null result means the source had nothing usable; keep the original
        // card visible and surface a retry instead of an empty page.
        _detail = collection;
        _error = collection == null
            ? 'Couldn\'t load this ${_kindLabel.toLowerCase()}.'
            : null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Couldn\'t load this ${_kindLabel.toLowerCase()}.';
        _loading = false;
      });
    }
  }

  String get _kindLabel => switch (widget.collection.kind) {
    CollectionKind.album => 'Album',
    CollectionKind.playlist => 'Playlist',
    CollectionKind.chart => 'Chart',
    CollectionKind.station => 'Station',
    CollectionKind.video => 'Video',
  };

  bool get _isGenre => widget.collection.id.startsWith('genre:');

  /// Files imported from device storage; these are stored apart from the
  /// library store because they also carry a path on disk.
  bool get _isOnDevice => widget.collection.id.startsWith('local:');

  /// Backed by a store rather than a network fetch.
  bool get _isLocal =>
      widget.collection.id.startsWith('user:') ||
      widget.collection.id.startsWith('import:') ||
      _isOnDevice;

  bool get _isImport => widget.collection.id.startsWith('import:');

  /// Only lists the user owns can be rearranged: imports are refreshed by
  /// re-importing and network collections come back in the source's order.
  bool get _canReorder =>
      (widget.collection.id.startsWith('user:') ||
          (widget.collection.id.startsWith('local:album:'))) &&
      (_detail?.songs.length ?? 0) > 1;

  bool get _canSort => _allSongs().length > 1;

  /// Playlist membership is editable here because added songs are kept in the
  /// library store, on top of the catalogue's own list.
  bool get _canAddSongs =>
      widget.collection.kind == CollectionKind.playlist && !_isOnDevice;

  /// True when [song] is not part of the source's list and only lives in the
  /// local overlay, which is what makes it removable.
  bool _isExtra(Song song) {
    if (!_canAddSongs) return false;
    final owned = (_detail?.songs ?? const <Song>[]).any(
      (s) => s.id == song.id,
    );
    return !owned;
  }

  /// Genre tiles open a popularity chart, so the label reads as a song list
  /// rather than a "chart" the user never picked.
  String get _sectionLabel => _isGenre ? 'Popular songs' : _kindLabel;

  void _play(Song song, List<Song> queue) {
    // A mix rather than the list verbatim: the tapped row, the two below it,
    // then that song's radio.
    context.read<PlayerController>().playMix(
      song,
      source: queue,
      label: _detail?.title,
    );
    openNowPlaying(context);
  }

  void _playAll() {
    final songs = _visibleSongs();
    if (songs.isEmpty) return;
    // The play button on an album means the album, in its own order — only a
    // tapped row turns into a mix.
    context.read<PlayerController>().playSong(
      songs.first,
      queue: songs,
      label: _detail?.title,
    );
    openNowPlaying(context);
  }

  void _shuffleAll() {
    final songs = _visibleSongs();
    if (songs.isEmpty) return;
    // One call so shuffle is applied *before* the queue is loaded; toggling
    // afterwards raced a second load and could restart or skip the song.
    context.read<PlayerController>().playSong(
      songs[_random.nextInt(songs.length)],
      queue: songs,
      label: _detail?.title,
      shuffle: true,
    );
    openNowPlaying(context);
  }

  Future<void> _openSortSheet() async {
    final detail = _detail;
    if (detail == null) return;
    final picked = await showTrackSortSheet(
      context,
      songs: detail.songs,
      view: _view,
      allowCustom: _canReorder,
    );
    if (picked == null || !mounted) return;
    setState(() => _view = picked);
  }

  void _toggleEditing() {
    setState(() {
      _editing = !_editing;
      // A hand-sorted list would hide the real order, so editing starts from
      // the saved one and the sort comes back when editing ends.
      if (_editing) _view = const TrackView();
    });
  }

  Future<void> _reorder(int oldIndex, int newIndex) async {
    final detail = _detail;
    if (detail == null) return;
    // Move on screen first so the row follows the finger, then persist.
    final songs = [...detail.songs];
    var target = newIndex;
    if (target > oldIndex) target -= 1;
    if (target < 0) target = 0;
    if (target >= songs.length) target = songs.length - 1;
    if (target == oldIndex) return;
    setState(() {
      songs.insert(target, songs.removeAt(oldIndex));
      _detail = detail.copyWith(songs: songs, songCount: songs.length);
    });
    if (_isOnDevice) {
      final saved = await context.read<LocalLibrary>().reorder(
        songs.map((s) => s.id).toList(),
      );
      if (!saved && mounted) _load();
      return;
    }
    final saved = await context.read<LibraryStore>().reorderAlbumSong(
      detail.id,
      oldIndex,
      newIndex,
    );
    if (!saved && mounted) _load();
  }

  /// Forgets an imported file. The audio file itself is left alone — it is the
  /// user's, and deleting it from disk behind their back would be rude.
  Future<void> _removeLocal(Song song) async {
    await context.read<LocalLibrary>().removeSongs([song.id]);
    if (!mounted) return;
    if ((_detail?.songs.length ?? 0) <= 1) {
      Navigator.of(context).maybePop();
      return;
    }
    _load();
  }

  /// Apple Music's "+" means "keep this in my library". Aria has no cloud
  /// library, so the same tap makes a local album holding these songs.
  Future<void> _addToLibrary() async {
    final detail = _detail;
    final songs = _allSongs();
    if (detail == null || songs.isEmpty) return;
    final library = context.read<LibraryStore>();
    if (_isLocal) {
      _toast('Already in your library');
      return;
    }
    if (library.albums.any((a) => a.title == detail.title)) {
      _toast('Already in your library');
      return;
    }
    final album = await library.createAlbum(detail.title, first: songs.first);
    for (final song in songs.skip(1)) {
      await library.addToAlbum(album.id, song);
    }
    if (!mounted) return;
    _toast('Added to your library');
  }

  /// Opens the picker for adding songs to a catalogue playlist.
  Future<void> _addSongs() async {
    final detail = _detail;
    if (detail == null) return;
    await showAddSongs(context, detail);
    if (!mounted) return;
    // The overlay is read while building, so a rebuild is all it takes.
    setState(() {});
  }

  void _toast(String message) {
    showCupertinoDialog<void>(
      context: context,
      builder: (dialogContext) => AriaDialog<void>(
        title: message,
        actions: [AriaDialogAction(label: 'OK')],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The playlist overlay lives in the library store, so the list has to
    // rebuild when a song is added or removed from another route.
    if (_canAddSongs) context.watch<LibraryStore>();
    final detail = _detail;
    final songs = _visibleSongs();
    final filtering = _view.query.trim().isNotEmpty && !_editing;

    return CupertinoPageScaffold(
      backgroundColor: AppleColors.backgroundOf(context),
      child: CustomScrollView(
        slivers: [
          CupertinoSliverNavigationBar(
            backgroundColor: AppleColors.backgroundOf(context),
            border: null,
            previousPageTitle: null,
            largeTitle: Text(detail?.title ?? widget.collection.title),
            trailing: _editing
                ? CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(44, 32),
                    onPressed: _toggleEditing,
                    child: Text(
                      'Done',
                      style: AppleText.callout(context).copyWith(
                        color: AppleColors.brandOf(context),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_canSort)
                        CupertinoButton(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(32, 32),
                          onPressed: _openSortSheet,
                          child: Icon(
                            CupertinoIcons.arrow_up_arrow_down,
                            size: 20,
                            color: AppleColors.brandOf(context),
                          ),
                        ),
                      if (_canReorder)
                        CupertinoButton(
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(38, 32),
                          onPressed: _toggleEditing,
                          child: Text(
                            'Edit',
                            style: AppleText.callout(context).copyWith(
                              color: AppleColors.brandOf(context),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
          if (_loading && detail == null)
            const SliverFillRemaining(
              child: Center(child: CupertinoActivityIndicator(radius: 12)),
            )
          else if (_error != null && detail == null)
            SliverFillRemaining(
              child: StateMessage(
                icon: CupertinoIcons.wifi_exclamationmark,
                title: _error!,
                onRetry: _load,
              ),
            )
          else if (detail != null) ...[
            SliverToBoxAdapter(
              child: _Header(
                collection: detail,
                accent: _accent,
                onPlay: _playAll,
                onShuffle: _shuffleAll,
                onAdd: _addToLibrary,
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                child: Row(
                  children: [
                    Text(
                      (_editing ? 'Drag to reorder' : _sectionLabel)
                          .toUpperCase(),
                      style: AppleText.caption2(context).copyWith(
                        letterSpacing: 0.6,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (!_editing && detail.year.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Text(
                        '· ${detail.year}',
                        style: AppleText.caption2(context),
                      ),
                    ],
                    const Spacer(),
                    if (_canAddSongs && !_editing) ...[
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, 24),
                        onPressed: _addSongs,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              CupertinoIcons.add,
                              size: 13,
                              color: AppleColors.brandOf(context),
                            ),
                            const SizedBox(width: 2),
                            Text(
                              'Add Songs',
                              style: AppleText.caption(context).copyWith(
                                color: AppleColors.brandOf(context),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    if (detail.songs.isNotEmpty)
                      Text(
                        filtering
                            ? '${songs.length} of ${_allSongs().length}'
                            : '${_allSongs().length} songs',
                        style: AppleText.caption2(context),
                      ),
                  ],
                ),
              ),
            ),
            if (_allSongs().isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: StateMessage(
                  icon: CupertinoIcons.music_note_list,
                  title: _isImport
                      ? 'No songs matched'
                      : (_canAddSongs
                            ? 'This playlist is empty'
                            : 'This album is empty'),
                  message: _isImport
                      ? 'Nothing from this playlist could be found in the '
                            'catalogue. Try importing it again later.'
                      : 'Tap ⋯ on any song and choose Add to Album…',
                  onRetry: _canAddSongs ? _addSongs : null,
                  retryLabel: _canAddSongs ? 'Add Songs' : 'Try Again',
                ),
              )
            else if (songs.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: StateMessage(
                  icon: CupertinoIcons.search,
                  title: 'Nothing matches “${_view.query.trim()}”',
                  message: 'Try a different title, artist or album.',
                  onRetry: () => setState(() => _view = const TrackView()),
                  retryLabel: 'Clear Filter',
                ),
              )
            else if (_editing)
              SliverReorderableList(
                itemCount: songs.length,
                onReorder: _reorder,
                proxyDecorator: (child, index, animation) {
                  return Container(
                    decoration: BoxDecoration(
                      color: AppleColors.groupedElevatedOf(context),
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(
                            0xFF000000,
                          ).withValues(alpha: 0.18),
                          blurRadius: 16,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: child,
                  );
                },
                itemBuilder: (context, i) {
                  final song = songs[i];
                  return _ReorderableTrack(
                    // Song ids are unique inside an album, so this doubles as a
                    // stable key for the drag animation.
                    key: ValueKey(song.id),
                    song: song,
                    index: i + 1,
                    onTap: () => _play(song, songs),
                  );
                },
              )
            else
              SliverList.builder(
                itemCount: songs.length,
                itemBuilder: (context, i) {
                  final song = songs[i];
                  return TrackRow(
                    song: song,
                    index: i + 1,
                    showArt: false,
                    isCurrent: context.watch<PlayerController>().isCurrent(
                      song,
                    ),
                    trailing: DownloadBadge(song: song),
                    onTap: () => _play(song, songs),
                    onMore: () => _songActions(song, songs),
                  );
                },
              ),
            SliverToBoxAdapter(
              child: SizedBox(height: context.overlayInset + 24),
            ),
          ],
        ],
      ),
    );
  }

  void _songActions(Song song, List<Song> queue) {
    final library = context.read<LibraryStore>();
    final player = context.read<PlayerController>();
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetContext) => CupertinoActionSheet(
        title: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        message: Text(
          song.artist,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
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
          if (widget.collection.id.startsWith('user:'))
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () {
                Navigator.of(sheetContext).pop();
                library.removeFromAlbum(widget.collection.id, song);
                _load();
              },
              child: const Text('Remove from Album'),
            ),
          if (_isExtra(song))
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () {
                Navigator.of(sheetContext).pop();
                library.removeFromPlaylist(widget.collection.id, song);
                setState(() {});
              },
              child: const Text('Remove from Playlist'),
            ),
          if (_isOnDevice)
            CupertinoActionSheetAction(
              isDestructiveAction: true,
              onPressed: () {
                Navigator.of(sheetContext).pop();
                _removeLocal(song);
              },
              child: const Text('Remove from Aria'),
            ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              player.enqueue(song, nextUp: true);
            },
            child: const Text('Play Next'),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              player.playMix(song, source: queue, label: _detail?.title);
              openNowPlaying(context);
            },
            child: const Text('Play Now'),
          ),
          // There is nothing to download: the file is already on the device.
          if (!_isOnDevice)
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

class _ReorderableTrack extends StatelessWidget {
  const _ReorderableTrack({
    super.key,
    required this.song,
    required this.index,
    required this.onTap,
  });

  final Song song;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppleColors.backgroundOf(context),
      child: TrackRow(
        song: song,
        index: index,
        showArt: false,
        isCurrent: context.watch<PlayerController>().isCurrent(song),
        onTap: onTap,
        trailing: ReorderableDelayedDragStartListener(
          index: index - 1,
          child: Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Icon(
              CupertinoIcons.line_horizontal_3,
              size: 20,
              color: AppleColors.tertiaryLabelOf(context),
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatefulWidget {
  const _Header({
    required this.collection,
    required this.accent,
    required this.onPlay,
    required this.onShuffle,
    required this.onAdd,
  });

  final Collection collection;
  final Color? accent;
  final VoidCallback onPlay;
  final VoidCallback onShuffle;
  final VoidCallback onAdd;

  @override
  State<_Header> createState() => _HeaderState();
}

class _HeaderState extends State<_Header> {
  Color? _extracted;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The accent is tuned for the ambient appearance, so a light/dark switch
    // has to re-sample the artwork. This cannot run in initState: reading the
    // theme there would touch an inherited widget too early.
    _extract();
  }

  Brightness? _paletteBrightness;

  /// "Playlist · 2 hr 14 min", skipping whatever is unknown.
  ///
  /// The subtitle already carries the source's own meta (artist, year) and the
  /// list header below counts the rows, so this line only adds the kind and the
  /// running time that make it obvious what the page holds before it plays.
  static String _metaLine(Collection c) {
    final parts = <String>[_kindName(c.kind)];
    final total = c.totalDuration;
    if (total != null) parts.add(_durationLabel(total));
    return parts.join(' · ');
  }

  static String _kindName(CollectionKind kind) => switch (kind) {
    CollectionKind.album => 'Album',
    CollectionKind.playlist => 'Playlist',
    CollectionKind.chart => 'Chart',
    CollectionKind.station => 'Station',
    CollectionKind.video => 'Video',
  };

  static String _durationLabel(Duration total) {
    final hours = total.inHours;
    final minutes = total.inMinutes.remainder(60);
    if (hours > 0) return '$hours hr $minutes min';
    if (minutes > 0) return '$minutes min';
    return '${total.inSeconds}s';
  }

  Future<void> _extract() async {
    if (widget.collection.imageUrl.isEmpty) return;
    final brightness = context.brightness;
    if (_paletteBrightness == brightness && _extracted != null) return;
    _paletteBrightness = brightness;
    final color = await ArtworkPalette.fromUrl(
      widget.collection.imageUrl,
      brightness,
    );
    if (!mounted) return;
    setState(() => _extracted = color);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.collection;
    final tint = widget.accent ?? _extracted;
    final isDark = context.isDark;
    final meta = _metaLine(c);
    final kindLabel = _kindName(c.kind);

    return Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        // One wash only: blurred artwork that dissolves into the page, with a
        // short accent tint at the top. Painting a second gradient under the
        // backdrop is what produced the muddy band halfway down the header.
        Positioned.fill(
          child: c.imageUrl.isEmpty
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        (tint ?? AppleColors.groupedOf(context)).withValues(
                          alpha: isDark ? 0.55 : 0.35,
                        ),
                        AppleColors.backgroundOf(context),
                      ],
                    ),
                  ),
                )
              : ArtworkBackdrop(
                  imageUrl: c.imageUrl,
                  blurSigma: 70,
                  opacity: isDark ? 0.72 : 0.8,
                  tint: tint,
                  tintAlpha: isDark ? 0.45 : 0.3,
                  fadeToBackground: true,
                ),
        ),
        Padding(
          // A little headroom above the artwork so it does not butt up against
          // the navigation bar's large title.
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: c.kind == CollectionKind.station && c.imageUrl.isEmpty
                    ? Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(
                                0xFF000000,
                              ).withValues(alpha: 0.22),
                              blurRadius: 18,
                              offset: const Offset(0, 10),
                            ),
                          ],
                        ),
                        child: const StationCover(size: 216, radius: 10),
                      )
                    : AlbumArt(
                        imageUrl: c.imageUrl,
                        size: 216,
                        radius: 10,
                        shadow: true,
                      ),
              ),
              const SizedBox(height: 18),
              Text(
                c.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppleText.title2(
                  context,
                ).copyWith(fontSize: 24, letterSpacing: 0.2),
              ),
              if (c.subtitle.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  c.subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppleText.subhead(context).copyWith(
                    color: AppleColors.brandOf(context),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
              if (meta.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  meta,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppleText.caption(
                    context,
                  ).copyWith(color: AppleColors.secondaryLabelOf(context)),
                ),
              ],
              if (c.about.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  c.about,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: AppleText.footnote(
                    context,
                  ).copyWith(color: AppleColors.secondaryLabelOf(context)),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  _RoundAction(
                    icon: CupertinoIcons.shuffle,
                    label: 'Shuffle',
                    onTap: widget.onShuffle,
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: _PlayPill(onTap: widget.onPlay)),
                  const SizedBox(width: 12),
                  _RoundAction(
                    icon: CupertinoIcons.add,
                    label: 'Add to Library',
                    onTap: widget.onAdd,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // Says where this page comes from, the way a store listing does.
              Row(
                children: [
                  // The wordmark's ink sits high inside its box, so push it
                  // back down onto the caption's optical centre.
                  const Padding(
                    padding: EdgeInsets.only(top: 0.5),
                    child: Wordmark(height: 12),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    kindLabel,
                    style: AppleText.caption2(context).copyWith(
                      letterSpacing: 0.6,
                      fontWeight: FontWeight.w600,
                      color: AppleColors.tertiaryLabelOf(context),
                    ),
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

/// Circular outline button used either side of the Play pill.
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
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size(46, 46),
      pressedOpacity: 0.5,
      onPressed: onTap,
      // The heading already names the collection, so the label is only read
      // out by assistive tech.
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
