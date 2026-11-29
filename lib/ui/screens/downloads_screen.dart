import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/song.dart';
import '../../services/download_manager.dart';
import '../../services/download_store.dart';
import '../../services/player_controller.dart';
import '../apple_theme.dart';
import '../nav.dart';
import '../widgets/aria_dialog.dart';
import '../widgets/artwork.dart';
import '../widgets/track_row.dart';
import 'now_playing.dart';

/// Everything held offline: what is finished, what is still running, and how
/// much space the whole cache takes.
class DownloadsScreen extends StatelessWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<DownloadStore>();

    return CupertinoPageScaffold(
      backgroundColor: AppleColors.groupedOf(context),
      child: CustomScrollView(
        slivers: [
          CupertinoSliverNavigationBar(
            largeTitle: const Text('Downloads'),
            backgroundColor: AppleColors.groupedOf(context),
            border: null,
            trailing: store.count == 0
                ? null
                : CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(34, 34),
                    onPressed: () => _confirmClear(context, store),
                    child: Text(
                      'Edit',
                      style: AppleText.subhead(
                        context,
                      ).copyWith(color: AppleColors.brandOf(context)),
                    ),
                  ),
          ),
          if (store.count == 0 && !store.isBusy)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: StateMessage(
                icon: CupertinoIcons.arrow_down_circle,
                title: 'Nothing downloaded',
                message:
                    'Tap the download arrow on any song to keep it on this '
                    'device. Downloaded tracks play with no connection.',
              ),
            )
          else
            SliverToBoxAdapter(child: _Body(store: store)),
        ],
      ),
    );
  }

  Future<void> _confirmClear(BuildContext context, DownloadStore store) async {
    final manager = context.read<DownloadManager>();
    final confirmed = await showAriaDialog<bool>(
      context: context,
      title: 'Remove All Downloads?',
      message:
          '${store.count} tracks and ${formatBytes(store.totalBytes)} will be '
          'deleted. They stay in your library and stream again.',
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
    if (confirmed != true) return;
    for (final entry in store.downloads) {
      await manager.delete(entry.song);
    }
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.store});

  final DownloadStore store;

  @override
  Widget build(BuildContext context) {
    final active = store.active;
    final done = store.downloads;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (active.isNotEmpty) ...[
          _SectionHeader(title: 'Downloading', detail: '${active.length} left'),
          for (final entry in active) _ActiveRow(entry: entry),
          const SizedBox(height: 8),
        ],
        if (done.isNotEmpty) ...[
          _SectionHeader(
            title: 'On This Device',
            detail: '${store.count} songs · ${formatBytes(store.totalBytes)}',
          ),
          for (final entry in done)
            TrackRow(
              song: entry.song,
              showArt: true,
              isCurrent: context.watch<PlayerController>().isCurrent(
                entry.song,
              ),
              onTap: () => _play(context, entry.song, done),
              onMore: () => _songActions(context, entry.song),
            ),
        ],
        SizedBox(height: context.overlayInset + 32),
      ],
    );
  }

  void _play(BuildContext context, Song song, List<DownloadEntry> entries) {
    final queue = [for (final e in entries) e.song];
    context.read<PlayerController>().playSong(song, queue: queue);
    openNowPlaying(context);
  }

  void _songActions(BuildContext context, Song song) {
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
              context.read<PlayerController>().enqueue(song, nextUp: true);
            },
            child: const Text('Play Next'),
          ),
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.of(sheetContext).pop();
              context.read<DownloadManager>().delete(song);
            },
            child: const Text('Remove Download'),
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

/// A queued or in-flight track: cover, title, live progress, cancel.
class _ActiveRow extends StatelessWidget {
  const _ActiveRow({required this.entry});

  final DownloadEntry entry;

  @override
  Widget build(BuildContext context) {
    final progress = entry.progress;
    final detail = switch (entry.status) {
      DownloadStatus.queued => 'Waiting…',
      DownloadStatus.downloading when progress == null => formatBytes(
        entry.received,
      ),
      DownloadStatus.downloading =>
        '${(progress! * 100).round()}% of ${formatBytes(entry.total)}',
      DownloadStatus.failed => entry.error ?? 'Download failed',
      _ => '',
    };

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          AlbumArt(imageUrl: entry.song.imageUrl, size: 48, radius: 6),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  entry.song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppleText.body(
                    context,
                  ).copyWith(color: AppleColors.labelOf(context)),
                ),
                const SizedBox(height: 3),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppleText.footnote(context).copyWith(
                    color: entry.status == DownloadStatus.failed
                        ? CupertinoColors.systemRed.resolveFrom(context)
                        : null,
                  ),
                ),
                if (entry.status == DownloadStatus.downloading) ...[
                  const SizedBox(height: 6),
                  _ProgressBar(value: progress),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(34, 34),
            pressedOpacity: 0.4,
            onPressed: () => _cancel(context),
            child: Icon(
              entry.status == DownloadStatus.failed
                  ? CupertinoIcons.refresh
                  : CupertinoIcons.xmark_circle_fill,
              size: 20,
              color: AppleColors.tertiaryLabelOf(context),
            ),
          ),
        ],
      ),
    );
  }

  void _cancel(BuildContext context) {
    final manager = context.read<DownloadManager>();
    if (entry.status == DownloadStatus.failed) {
      manager.enqueue(entry.song);
    } else {
      manager.cancel(entry.song);
    }
  }
}

/// A 3 px bar. Cupertino has no linear progress widget, and pulling in
/// Material's for three pixels is not worth the theme baggage.
class _ProgressBar extends StatelessWidget {
  const _ProgressBar({this.value});

  final double? value;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(1.5),
      child: SizedBox(
        height: 3,
        child: LayoutBuilder(
          builder: (context, constraints) => Stack(
            children: [
              Container(color: AppleColors.fillOf(context)),
              FractionallySizedBox(
                widthFactor: (value ?? 0).clamp(0.0, 1.0),
                child: Container(color: AppleColors.brandOf(context)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.detail});

  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          Text(title, style: AppleText.title3(context)),
          const Spacer(),
          Text(detail, style: AppleText.footnote(context)),
        ],
      ),
    );
  }
}

/// "1.4 MB" / "820 KB" — sizes shown next to a download have to be readable at
/// a glance, so they never go past one decimal.
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final text = value >= 100 || value == value.roundToDouble()
      ? value.round().toString()
      : value.toStringAsFixed(1);
  return '$text ${units[unit]}';
}
