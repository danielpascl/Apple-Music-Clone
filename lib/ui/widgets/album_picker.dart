import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/collection.dart';
import '../../models/song.dart';
import '../../services/library_store.dart';
import '../apple_theme.dart';
import 'aria_dialog.dart';

/// Presents the "Add to Album" flow for [song].
///
/// Lists the user's albums with a "New Album…" entry, then confirms the result
/// in a short banner so the action never feels like it did nothing.
Future<void> showAddToAlbum(BuildContext context, Song song) async {
  final library = context.read<LibraryStore>();
  final albums = library.albums;

  final choice = await showCupertinoModalPopup<Object>(
    context: context,
    builder: (sheetContext) => CupertinoActionSheet(
      title: const Text('Add to Album'),
      message: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: [
        CupertinoActionSheetAction(
          onPressed: () => Navigator.of(sheetContext).pop(_newAlbum),
          child: const Text('New Album…'),
        ),
        for (final album in albums)
          CupertinoActionSheetAction(
            onPressed: () => Navigator.of(sheetContext).pop(album),
            child: Text(
              album.songs.any((s) => s.id == song.id)
                  ? '${album.title} (already added)'
                  : album.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      cancelButton: CupertinoActionSheetAction(
        isDefaultAction: true,
        onPressed: () => Navigator.of(sheetContext).pop(),
        child: const Text('Cancel'),
      ),
    ),
  );

  if (choice == null || !context.mounted) return;

  if (identical(choice, _newAlbum)) {
    final name = await promptAlbumName(context, initial: song.title);
    if (name == null || name.isEmpty || !context.mounted) return;
    final album = await library.createAlbum(name, first: song);
    if (!context.mounted) return;
    _confirm(context, 'Added to ${album.title}');
    return;
  }

  final album = choice as Collection;
  final added = await library.addToAlbum(album.id, song);
  if (!context.mounted) return;
  _confirm(
    context,
    added ? 'Added to ${album.title}' : 'Already in ${album.title}',
  );
}

const _newAlbum = Object();

/// Asks for an album name, pre-filled with [initial]. Returns null on cancel.
Future<String?> promptAlbumName(BuildContext context, {String? initial}) {
  final controller = TextEditingController(text: initial ?? '');
  return showAriaDialog<String>(
    context: context,
    title: 'New Album',
    content: CupertinoTextField(
      controller: controller,
      autofocus: true,
      placeholder: 'Album name',
      textCapitalization: TextCapitalization.words,
      clearButtonMode: OverlayVisibilityMode.editing,
      onSubmitted: (value) => Navigator.of(context).pop(value),
    ),
    actions: [
      AriaDialogAction(
        label: 'Cancel',
        onPressed: (dialogContext) => Navigator.of(dialogContext).pop(),
      ),
      AriaDialogAction(
        label: 'Save',
        isDefaultAction: true,
        onPressed: (dialogContext) =>
            Navigator.of(dialogContext).pop(controller.text),
      ),
    ],
  );
}

void _confirm(BuildContext context, String message) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;

  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _Toast(
      message: message,
      onDone: () {
        if (entry.mounted) entry.remove();
      },
    ),
  );
  overlay.insert(entry);
}

/// Small auto-dismissing banner. The app is Cupertino-only, so there is no
/// ScaffoldMessenger to borrow.
class _Toast extends StatefulWidget {
  const _Toast({required this.message, required this.onDone});

  final String message;
  final VoidCallback onDone;

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  )..forward();

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 1600), () async {
      if (!mounted) return;
      await _controller.reverse();
      if (mounted) widget.onDone();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 32,
      right: 32,
      bottom: context.overlayInset + 24,
      child: IgnorePointer(
        child: FadeTransition(
          opacity: _controller,
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: CupertinoColors.black.withValues(alpha: 0.82),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 11,
                ),
                child: Text(
                  widget.message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: CupertinoColors.white,
                    fontSize: 14,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
