import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/song.dart';
import '../../services/download_manager.dart';
import '../../services/download_store.dart';
import '../apple_theme.dart';

/// The offline affordance for one track: an arrow to start, a ring while it
/// runs, a filled tick once the file is on disk.
///
/// Every lookup of [DownloadStore] and [DownloadManager] is nullable so a
/// screen rendered without the providers — a widget test, for instance — just
/// renders the resting state instead of throwing.
class DownloadButton extends StatelessWidget {
  const DownloadButton({super.key, required this.song, this.size = 22});

  final Song song;
  final double size;

  @override
  Widget build(BuildContext context) {
    final store = Provider.of<DownloadStore?>(context);
    if (store == null) return SizedBox(width: size + 12, height: size);

    final entry = store.entryOf(song.id);
    final status = entry?.status ?? DownloadStatus.none;
    final manager = Provider.of<DownloadManager?>(context, listen: false);
    final tint = switch (status) {
      DownloadStatus.done => AppleColors.brandOf(context),
      DownloadStatus.failed => CupertinoColors.systemRed.resolveFrom(context),
      _ => AppleColors.tertiaryLabelOf(context),
    };

    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: Size(size + 12, size + 12),
      pressedOpacity: 0.4,
      onPressed: manager == null
          ? null
          : () => _onTap(context, manager, status),
      child: SizedBox(
        width: size,
        height: size,
        child: switch (status) {
          DownloadStatus.done => Icon(
            CupertinoIcons.check_mark_circled_solid,
            size: size,
            color: tint,
          ),
          DownloadStatus.queued => Icon(
            CupertinoIcons.clock,
            size: size - 2,
            color: tint,
          ),
          DownloadStatus.downloading => _ProgressRing(
            value: entry?.progress,
            size: size,
          ),
          DownloadStatus.failed => Icon(
            CupertinoIcons.exclamationmark_circle,
            size: size,
            color: tint,
          ),
          DownloadStatus.none => Icon(
            CupertinoIcons.arrow_down_circle,
            size: size,
            color: tint,
          ),
        },
      ),
    );
  }

  void _onTap(
    BuildContext context,
    DownloadManager manager,
    DownloadStatus status,
  ) {
    switch (status) {
      case DownloadStatus.done:
        _confirmRemove(context, manager);
      case DownloadStatus.failed:
        manager.enqueue(song);
      case DownloadStatus.queued:
      case DownloadStatus.downloading:
        manager.cancel(song);
      case DownloadStatus.none:
        manager.enqueue(song);
    }
  }

  /// Removing a file is silent from the listener's point of view, so it asks.
  Future<void> _confirmRemove(
    BuildContext context,
    DownloadManager manager,
  ) async {
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: const Text('Remove Download?'),
        content: Text(
          '"${song.title}" will stream again instead of playing offline.',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true) await manager.delete(song);
  }
}

/// A compact, non-interactive marker for a row: nothing at all when the track
/// is not downloaded, a ring while it runs, a tick once it is on disk.
///
/// Apple Music only shows download state in lists, leaving the action to the
/// context menu — this keeps the rows from turning into button strips.
class DownloadBadge extends StatelessWidget {
  const DownloadBadge({super.key, required this.song, this.size = 15});

  final Song song;
  final double size;

  @override
  Widget build(BuildContext context) {
    final store = Provider.of<DownloadStore?>(context);
    if (store == null) return const SizedBox.shrink();

    final entry = store.entryOf(song.id);
    if (entry == null) return const SizedBox.shrink();

    return switch (entry.status) {
      DownloadStatus.done => Icon(
        CupertinoIcons.check_mark_circled_solid,
        size: size,
        color: AppleColors.tertiaryLabelOf(context),
      ),
      DownloadStatus.downloading => SizedBox(
        width: size,
        height: size,
        child: _ProgressRing(value: entry.progress, size: size),
      ),
      DownloadStatus.queued => Icon(
        CupertinoIcons.clock,
        size: size - 1,
        color: AppleColors.quaternaryLabelOf(context),
      ),
      DownloadStatus.failed => Icon(
        CupertinoIcons.exclamationmark_circle,
        size: size,
        color: CupertinoColors.systemRed.resolveFrom(context),
      ),
      DownloadStatus.none => const SizedBox.shrink(),
    };
  }
}

/// Action-sheet entries for [song], or an empty list when downloads are not
/// wired up in this tree. [dismiss] closes the sheet before the action runs.
List<Widget> downloadActions({
  required BuildContext context,
  required Song song,
  required VoidCallback dismiss,
}) {
  final store = Provider.of<DownloadStore?>(context);
  final manager = Provider.of<DownloadManager?>(context, listen: false);
  if (store == null || manager == null) return const [];

  final status = store.statusOf(song.id);
  return [
    if (status == DownloadStatus.none || status == DownloadStatus.failed)
      CupertinoActionSheetAction(
        onPressed: () {
          dismiss();
          manager.enqueue(song);
        },
        child: const Text('Download'),
      ),
    if (status == DownloadStatus.queued || status == DownloadStatus.downloading)
      CupertinoActionSheetAction(
        onPressed: () {
          dismiss();
          manager.cancel(song);
        },
        child: const Text('Cancel Download'),
      ),
    if (status == DownloadStatus.done)
      CupertinoActionSheetAction(
        isDestructiveAction: true,
        onPressed: () {
          dismiss();
          manager.delete(song);
        },
        child: const Text('Remove Download'),
      ),
  ];
}

/// A ring that fills in [value], or spins when the length is still unknown.
class _ProgressRing extends StatelessWidget {
  const _ProgressRing({this.value, required this.size});

  final double? value;
  final double size;

  @override
  Widget build(BuildContext context) {
    final track = AppleColors.fillOf(context);
    final tint = AppleColors.secondaryLabelOf(context);
    final progress = value;
    if (progress == null) {
      return CupertinoActivityIndicator(radius: size * 0.38);
    }
    return CustomPaint(
      size: Size(size, size),
      painter: _RingPainter(progress: progress, track: track, tint: tint),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.progress,
    required this.track,
    required this.tint,
  });

  final double progress;
  final Color track;
  final Color tint;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide - 3) / 2;
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = track;
    canvas.drawCircle(center, radius, base);

    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..color = tint;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -1.5708,
      6.2832 * progress.clamp(0.0, 1.0),
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress || old.track != track || old.tint != tint;
}
