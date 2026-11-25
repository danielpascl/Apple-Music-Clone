import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/collection.dart';
import '../../models/song.dart';
import '../../services/library_store.dart';
import '../../services/local_library.dart';
import '../../services/player_controller.dart';
import '../../services/download_store.dart';
import '../apple_theme.dart';
import '../nav.dart';
import '../widgets/album_picker.dart';
import '../widgets/aria_dialog.dart';
import '../widgets/artwork.dart';
import '../widgets/download_button.dart';
import '../widgets/track_row.dart';
import 'now_playing.dart';
import 'downloads_screen.dart';
import 'listening_screen.dart';
import 'local_import_screen.dart';
import 'spotify_import_screen.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  bool _showRecents = false;

  void _play(Song song, List<Song> queue) {
    context.read<PlayerController>().playSong(song, queue: queue);
    openNowPlaying(context);
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryStore>();
    final songs = _showRecents ? library.recents : library.favourites;
    final heading = _showRecents ? 'Recently Played' : 'Favourites';
    final downloadCount = context.watch<DownloadStore?>()?.count;
    final local = context.watch<LocalLibrary?>();

    return CupertinoPageScaffold(
      backgroundColor: AppleColors.backgroundOf(context),
      child: CustomScrollView(
        slivers: [
          CupertinoSliverNavigationBar(
            largeTitle: const Text('Library'),
            backgroundColor: AppleColors.backgroundOf(context),
            border: null,
            trailing: songs.isEmpty
                ? null
                : CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(34, 34),
                    onPressed: () {
                      if (_showRecents) {
                        library.clearRecents();
                      }
                    },
                    child: _showRecents
                        ? Text(
                            'Clear',
                            style: AppleText.subhead(
                              context,
                            ).copyWith(color: AppleColors.brandOf(context)),
                          )
                        : Icon(
                            CupertinoIcons.search,
                            size: 22,
                            color: AppleColors.brandOf(context),
                          ),
                  ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
              child: CupertinoSlidingSegmentedControl<bool>(
                groupValue: _showRecents,
                backgroundColor: AppleColors.fillOf(context),
                thumbColor: AppleColors.groupedElevatedOf(context),
                onValueChanged: (v) =>
                    setState(() => _showRecents = v ?? false),
                children: const {
                  false: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    child: Text('Favourites', style: TextStyle(fontSize: 13)),
                  ),
                  true: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    child: Text('Recents', style: TextStyle(fontSize: 13)),
                  ),
                },
              ),
            ),
          ),
          if (songs.isNotEmpty)
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ShelfTitleRow(
                    title: heading,
                    count: songs.length,
                    onPlayAll: () => _play(songs.first, songs),
                  ),
                  for (final song in songs)
                    TrackRow(
                      song: song,
                      isCurrent: context.watch<PlayerController>().isCurrent(
                        song,
                      ),
                      trailing: DownloadBadge(song: song),
                      onTap: () => _play(song, songs),
                      onMore: () => _showSongActions(song),
                    ),
                ],
              ),
            )
          else
            SliverFillRemaining(
              hasScrollBody: false,
              child: StateMessage(
                icon: _showRecents ? CupertinoIcons.time : CupertinoIcons.heart,
                title: _showRecents
                    ? 'No listening history yet'
                    : 'No favourites yet',
                message: _showRecents
                    ? 'Tracks you play will show up here.'
                    : 'Tap the heart on any song to save it here.',
              ),
            ),
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 24),
                ShelfTitleRow(title: 'Your Library'),
                _LibraryTile(
                  icon: CupertinoIcons.heart_fill,
                  color: AppleColors.brandOf(context),
                  label: 'Favourite Songs',
                  count: library.favourites.length,
                  onTap: () => setState(() => _showRecents = false),
                ),
                _LibraryTile(
                  icon: CupertinoIcons.time_solid,
                  color: AppleColors.linkOf(context),
                  label: 'Recently Played',
                  count: library.recents.length,
                  onTap: () => setState(() => _showRecents = true),
                ),
                if (downloadCount != null && downloadCount > 0)
                  _LibraryTile(
                    icon: CupertinoIcons.arrow_down_circle_fill,
                    color: CupertinoColors.systemGreen.resolveFrom(context),
                    label: 'Downloads',
                    count: downloadCount,
                    onTap: () => Navigator.of(context).push(
                      CupertinoPageRoute<void>(
                        builder: (_) => const DownloadsScreen(),
                      ),
                    ),
                  ),
                const ListeningSummaryRow(),
                const SizedBox(height: 24),
                ShelfTitleRow(
                  title: 'My Albums',
                  count: library.albums.length,
                  trailing: CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(30, 30),
                    onPressed: _createAlbum,
                    child: Icon(
                      CupertinoIcons.add_circled,
                      size: 25,
                      color: AppleColors.brandOf(context),
                    ),
                  ),
                ),
                if (library.albums.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                    child: Text(
                      'Make your own albums from any song. Tap ⋯ on a track, '
                      'then Add to Album.',
                      style: AppleText.footnote(context),
                    ),
                  )
                else
                  for (final album in library.albums)
                    _AlbumRow(
                      album: album,
                      onTap: () => openCollection(context, album),
                      onMore: () => _albumActions(album),
                    ),
                const SizedBox(height: 24),
                ShelfTitleRow(
                  title: 'Imported',
                  count: library.imports.length,
                  trailing: CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(30, 30),
                    onPressed: () => showSpotifyImport(context),
                    child: Icon(
                      CupertinoIcons.cloud_download,
                      size: 24,
                      color: AppleColors.brandOf(context),
                    ),
                  ),
                ),
                if (library.imports.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                    child: Text(
                      'Bring a public Spotify playlist across. Each song is '
                      'looked up again in the catalogue.',
                      style: AppleText.footnote(context),
                    ),
                  )
                else
                  for (final playlist in library.imports)
                    _AlbumRow(
                      album: playlist,
                      onTap: () => openCollection(context, playlist),
                      onMore: () => _importActions(playlist),
                    ),
                const SizedBox(height: 24),
                ShelfTitleRow(
                  title: 'On this Device',
                  count: local?.count ?? 0,
                  trailing: CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(30, 30),
                    onPressed: () => showLocalImport(context),
                    child: Icon(
                      CupertinoIcons.add_circled,
                      size: 25,
                      color: AppleColors.brandOf(context),
                    ),
                  ),
                ),
                if (local == null || local.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                    child: Text(
                      'Play files you already own. Aria reads their tags and '
                      'covers, then plays them straight from storage.',
                      style: AppleText.footnote(context),
                    ),
                  )
                else ...[
                  _AlbumRow(
                    album: local.files,
                    onTap: () => openCollection(context, local.files),
                    onMore: () => _localActions(local.files),
                  ),
                  for (final album in local.collections)
                    _AlbumRow(
                      album: album,
                      onTap: () => openCollection(context, album),
                      onMore: () => _localActions(album),
                    ),
                ],
                SizedBox(height: context.overlayInset + 24),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showSongActions(Song song) {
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
              showAddToAlbum(context, song);
            },
            child: const Text('Add to Album…'),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              context.read<LibraryStore>().toggleFavourite(song);
            },
            child: const Text('Remove from Favourites'),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              context.read<PlayerController>().enqueue(song, nextUp: true);
            },
            child: const Text('Play Next'),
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

  Future<void> _createAlbum() async {
    final name = await promptAlbumName(context);
    if (name == null || name.trim().isEmpty || !mounted) return;
    await context.read<LibraryStore>().createAlbum(name);
  }

  void _albumActions(Collection album) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetContext) => CupertinoActionSheet(
        title: Text(album.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        message: Text('${album.songs.length} songs'),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              _renameAlbum(album);
            },
            child: const Text('Rename'),
          ),
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.of(sheetContext).pop();
              context.read<LibraryStore>().deleteAlbum(album.id);
            },
            child: const Text('Delete Album'),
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

  Future<void> _renameAlbum(Collection album) async {
    final name = await promptAlbumName(context, initial: album.title);
    if (name == null || name.trim().isEmpty || !mounted) return;
    await context.read<LibraryStore>().renameAlbum(album.id, name);
  }

  void _importActions(Collection playlist) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetContext) => CupertinoActionSheet(
        title: Text(
          playlist.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        message: Text('${playlist.songs.length} songs'),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              showSpotifyImport(context);
            },
            child: const Text('Import Another Playlist…'),
          ),
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.of(sheetContext).pop();
              _removeImport(playlist);
            },
            child: const Text('Remove from Library'),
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

  /// Removing an import throws away minutes of matching, so it asks first —
  /// unlike deleting a local album, which is instant and rebuildable.
  Future<void> _removeImport(Collection playlist) async {
    final confirmed = await showAriaDialog<bool>(
      context: context,
      title: 'Remove Import?',
      message:
          '"${playlist.title}" and its matched songs will be removed. '
          'Importing it again means matching every track from scratch.',
      actions: [
        AriaDialogAction(
          label: 'Cancel',
          onPressed: (dialogContext) => Navigator.of(dialogContext).pop(false),
        ),
        AriaDialogAction(
          label: 'Remove',
          isDestructiveAction: true,
          onPressed: (dialogContext) => Navigator.of(dialogContext).pop(true),
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    await context.read<LibraryStore>().deleteImport(playlist.id);
  }

  /// Local rows point at files the user owns, so "remove" only forgets the
  /// entry — nothing is deleted from storage. The sheet says so, because a
  /// library button that appears to delete music is a scary button.
  void _localActions(Collection collection) {
    final local = context.read<LocalLibrary?>();
    if (local == null) return;
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetContext) => CupertinoActionSheet(
        title: Text(
          collection.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        message: Text(
          '${collection.songs.length} songs · files stay on this device',
        ),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(sheetContext).pop();
              showLocalImport(context);
            },
            child: const Text('Add More Files…'),
          ),
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.of(sheetContext).pop();
              local.removeCollection(collection.id);
            },
            child: const Text('Remove from Aria'),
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

/// Compact album row for the Library's "My Albums" list.
class _AlbumRow extends StatelessWidget {
  const _AlbumRow({
    required this.album,
    required this.onTap,
    required this.onMore,
  });

  final Collection album;
  final VoidCallback onTap;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            AlbumArt(imageUrl: album.imageUrl, size: 52, radius: 6),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    album.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppleText.body(
                      context,
                    ).copyWith(color: AppleColors.labelOf(context)),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    album.songs.isEmpty
                        ? 'Empty album'
                        : '${album.songs.length} songs',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppleText.footnote(context),
                  ),
                ],
              ),
            ),
            CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(36, 36),
              onPressed: onMore,
              child: Icon(
                CupertinoIcons.ellipsis,
                size: 18,
                color: AppleColors.tertiaryLabelOf(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LibraryTile extends StatelessWidget {
  const _LibraryTile({
    required this.icon,
    required this.color,
    required this.label,
    required this.count,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String label;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: EdgeInsets.zero,
      pressedOpacity: 0.5,
      onPressed: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(7),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 17, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(label, style: AppleText.body(context))),
            Text('$count', style: AppleText.subhead(context)),
            const SizedBox(width: 6),
            Icon(
              CupertinoIcons.chevron_forward,
              size: 15,
              color: AppleColors.tertiaryLabelOf(context),
            ),
          ],
        ),
      ),
    );
  }
}

class ShelfTitleRow extends StatelessWidget {
  const ShelfTitleRow({
    super.key,
    required this.title,
    this.count,
    this.onPlayAll,
    this.trailing,
  });

  final String title;
  final int? count;
  final VoidCallback? onPlayAll;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
      child: Row(
        children: [
          // A shelf title can be long ("On this Device"), so it yields to the
          // buttons on the right instead of overflowing the row.
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppleText.title2(context),
                  ),
                ),
                if (count != null) ...[
                  const SizedBox(width: 6),
                  Text('$count', style: AppleText.subhead(context)),
                ],
              ],
            ),
          ),
          if (trailing != null) trailing!,
          if (onPlayAll != null)
            CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(30, 30),
              onPressed: onPlayAll,
              child: Icon(
                CupertinoIcons.play_circle_fill,
                size: 25,
                color: AppleColors.brandOf(context),
              ),
            ),
        ],
      ),
    );
  }
}

/// Kept for layout parity with the design's Library grid.
class LibraryGridTile extends StatelessWidget {
  const LibraryGridTile({
    super.key,
    required this.imageUrl,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  final String imageUrl;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AlbumArt(imageUrl: imageUrl, size: 150, radius: 8),
          const SizedBox(height: 6),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppleText.footnote(
              context,
            ).copyWith(color: AppleColors.labelOf(context)),
          ),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppleText.caption(context),
          ),
        ],
      ),
    );
  }
}
