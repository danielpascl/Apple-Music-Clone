import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/collection.dart';
import '../../services/local_importer.dart';
import '../../services/local_library.dart';
import '../apple_theme.dart';
import '../nav.dart';
import '../widgets/aria_dialog.dart';

/// "Add music from this device": pick audio files, read their tags, keep them in
/// the local library, then open the resulting album.
Future<void> showLocalImport(BuildContext context) async {
  final collection = await Navigator.of(context).push<Collection>(
    CupertinoPageRoute<Collection>(
      fullscreenDialog: true,
      builder: (_) => const LocalImportScreen(),
    ),
  );
  if (collection == null || !context.mounted) return;
  await openCollection(context, collection);
}

class LocalImportScreen extends StatefulWidget {
  const LocalImportScreen({super.key, this.importer});

  /// Injectable for tests; production builds the platform-backed importer.
  final LocalImporter? importer;

  @override
  State<LocalImportScreen> createState() => _LocalImportScreenState();
}

class _LocalImportScreenState extends State<LocalImportScreen> {
  late final LocalImporter _importer = widget.importer ?? LocalImporter();

  String _stage = 'Opening files…';
  int _done = 0;
  int _total = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    final library = context.read<LocalLibrary>();
    try {
      final paths = await _importer.pickAudioFiles();
      if (!mounted) return;
      // Backing out of the picker is a cancel, not a failure.
      if (paths == null) {
        Navigator.of(context).pop();
        return;
      }
      if (paths.isEmpty) {
        throw const _ImportError('No audio files were picked.');
      }

      setState(() {
        _stage = 'Reading tags…';
        _total = paths.length;
        _done = 0;
      });

      final outcome = await _importer.read(
        paths,
        onProgress: (done, total) {
          if (!mounted) return;
          setState(() {
            _done = done;
            _total = total;
          });
        },
      );
      if (!mounted) return;
      if (outcome.tracks.isEmpty) {
        throw const _ImportError(
          'None of these files could be read. Aria handles MP3, M4A, FLAC, '
          'OGG, Opus, WAV and AIFF.',
        );
      }

      setState(() => _stage = 'Saving…');
      await library.addAll(outcome.tracks);
      if (!mounted) return;

      if (outcome.failed > 0) {
        await _reportSkipped(outcome.skipped);
        if (!mounted) return;
      }

      final first = outcome.tracks.first.song;
      Navigator.of(
        context,
      ).pop(library.collectionById(LocalLibrary.albumIdOf(first)));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is _ImportError
            ? e.message
            : 'Couldn\'t import these files. Try again.';
      });
    }
  }

  Future<void> _reportSkipped(List<String> skipped) {
    final listed = skipped.take(5).map((name) => '• $name').join('\n');
    final extra = skipped.length > 5 ? '\n+${skipped.length - 5} more' : '';
    return showAriaDialog<void>(
      context: context,
      title: 'Skipped ${skipped.length} file(s)',
      message: 'These could not be read and were left out.',
      content: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          '$listed$extra',
          style: AppleText.footnote(context).copyWith(height: 1.5),
        ),
      ),
      actions: [AriaDialogAction(label: 'OK')],
    );
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;

    return CupertinoPageScaffold(
      backgroundColor: AppleColors.groupedOf(context),
      navigationBar: CupertinoNavigationBar(
        middle: const Text('Add from Device'),
        backgroundColor: AppleColors.groupedOf(context),
        border: null,
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ),
      child: SafeArea(
        child: error != null
            ? StateMessage(
                icon: CupertinoIcons.exclamationmark_circle,
                title: 'Import failed',
                message: error,
                onRetry: () {
                  setState(() {
                    _error = null;
                    _stage = 'Opening files…';
                    _done = 0;
                    _total = 0;
                  });
                  _run();
                },
              )
            : _Progress(stage: _stage, done: _done, total: _total),
      ),
    );
  }
}

class _ImportError implements Exception {
  const _ImportError(this.message);
  final String message;
}

class _Progress extends StatelessWidget {
  const _Progress({
    required this.stage,
    required this.done,
    required this.total,
  });

  final String stage;
  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    final value = total == 0 ? null : done / total;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CupertinoActivityIndicator(radius: 14),
            const SizedBox(height: 20),
            Text(
              stage,
              textAlign: TextAlign.center,
              style: AppleText.headline(context),
            ),
            if (total > 0) ...[
              const SizedBox(height: 6),
              Text('$done of $total', style: AppleText.footnote(context)),
            ],
            const SizedBox(height: 18),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: 6,
                width: 200,
                child: ColoredBox(
                  color: AppleColors.fillOf(context),
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: value ?? 0,
                    child: ColoredBox(color: AppleColors.brandOf(context)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
