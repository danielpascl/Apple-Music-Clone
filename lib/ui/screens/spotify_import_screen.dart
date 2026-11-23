import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../../models/collection.dart';
import '../../services/library_store.dart';
import '../../services/spotify_import.dart';
import '../../services/yt_music_api.dart';
import '../apple_theme.dart';
import '../nav.dart';
import '../widgets/aria_dialog.dart';

/// "Import from Spotify" flow: paste a playlist link, match it on YouTube
/// Music, then open the result.
Future<void> showSpotifyImport(BuildContext context) async {
  final url = await showCupertinoDialog<String>(
    context: context,
    builder: (_) => const _PlaylistLinkDialog(),
  );
  if (url == null || url.trim().isEmpty || !context.mounted) return;

  final id = SpotifyImportService.parseId(url);
  if (id == null) {
    await showAriaDialog<void>(
      context: context,
      title: 'Link not recognised',
      message:
          'Paste a Spotify playlist link, like\nopen.spotify.com/playlist/…',
      actions: [AriaDialogAction(label: 'OK')],
    );
    return;
  }

  if (!context.mounted) return;
  final collection = await Navigator.of(context).push<Collection>(
    CupertinoPageRoute<Collection>(
      fullscreenDialog: true,
      builder: (_) => SpotifyImportScreen(playlistId: id),
    ),
  );
  if (collection == null || !context.mounted) return;
  await openCollection(context, collection);
}

/// Asks for the playlist link and pre-fills whatever is already on the
/// clipboard, since the usual path is copying it from Spotify.
class _PlaylistLinkDialog extends StatefulWidget {
  const _PlaylistLinkDialog();

  @override
  State<_PlaylistLinkDialog> createState() => _PlaylistLinkDialogState();
}

class _PlaylistLinkDialogState extends State<_PlaylistLinkDialog> {
  final _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    _prefill();
  }

  Future<void> _prefill() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted || text.isEmpty || _controller.text.isNotEmpty) return;
    if (SpotifyImportService.parseId(text) == null) return;
    setState(() => _controller.text = text);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_controller.text);

  @override
  Widget build(BuildContext context) {
    return AriaDialog<String>(
      title: 'Import from Spotify',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CupertinoTextField(
            controller: _controller,
            autofocus: true,
            placeholder: 'Playlist link',
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            autocorrect: false,
            clearButtonMode: OverlayVisibilityMode.editing,
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 10),
          Text(
            'The playlist has to be public. Each song is looked up again on '
            'YouTube Music, so a few may not be found.',
            style: AppleText.caption(context),
          ),
        ],
      ),
      actions: [
        AriaDialogAction(
          label: 'Cancel',
          onPressed: (dialogContext) => Navigator.of(dialogContext).pop(),
        ),
        AriaDialogAction(
          label: 'Import',
          isDefaultAction: true,
          onPressed: (_) => _submit(),
        ),
      ],
    );
  }
}

/// Reads the playlist, matches every track, saves the result and pops with the
/// new collection.
class SpotifyImportScreen extends StatefulWidget {
  const SpotifyImportScreen({super.key, required this.playlistId, this.client});

  final String playlistId;

  /// Injectable for tests; production uses the default client.
  final http.Client? client;

  @override
  State<SpotifyImportScreen> createState() => _SpotifyImportScreenState();
}

class _SpotifyImportScreenState extends State<SpotifyImportScreen> {
  late final http.Client _client = widget.client ?? http.Client();
  bool _ownsClient = false;
  String _stage = 'Reading playlist…';
  int _done = 0;
  int _total = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ownsClient = widget.client == null;
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  @override
  void dispose() {
    if (_ownsClient) _client.close();
    super.dispose();
  }

  Future<void> _run() async {
    final service = SpotifyImportService(client: _client);
    final importer = SpotifyImporter(api: context.read<YtMusicApi>());
    final library = context.read<LibraryStore>();

    try {
      final playlist = await service.fetch(widget.playlistId);
      if (!mounted) return;
      if (playlist.tracks.isEmpty) {
        throw SpotifyImportException('This playlist has no songs.');
      }
      setState(() {
        _stage = 'Matching songs…';
        _total = playlist.tracks.length;
        _done = 0;
      });

      final result = await importer.run(
        playlist,
        onProgress: (done, total) {
          if (!mounted) return;
          setState(() {
            _done = done;
            _total = total;
          });
        },
      );
      if (!mounted) return;
      if (result.songs.isEmpty) {
        throw SpotifyImportException(
          'None of these songs are in the catalogue. Try another playlist.',
        );
      }

      final collection = await library.saveImport(
        Collection(
          id: 'import:${playlist.id}',
          title: playlist.name,
          subtitle: 'Imported from Spotify',
          imageUrl: playlist.coverUrl,
          kind: CollectionKind.playlist,
          songs: result.songs,
        ),
      );
      if (!mounted) return;

      if (result.missing.isNotEmpty) {
        await _reportShortfall(result);
        if (!mounted) return;
      }
      Navigator.of(context).pop(collection);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is SpotifyImportException
            ? e.message
            : 'Couldn\'t import this playlist. Try again.';
      });
    }
  }

  /// Importing is a re-match, not a copy, so the count is never guaranteed to
  /// be 1:1. Say so plainly instead of leaving a silently shorter playlist.
  Future<void> _reportShortfall(SpotifyImportResult result) {
    final missing = result.missing
        .take(5)
        .map((t) => '• ${t.title}')
        .join('\n');
    return showAriaDialog<void>(
      context: context,
      title: 'Matched ${result.matched} of ${result.total}',
      message:
          '${result.total - result.matched} song(s) aren\'t in the catalogue.',
      content: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          missing,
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
        middle: const Text('Import from Spotify'),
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
                    _stage = 'Reading playlist…';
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
            const SizedBox(height: 14),
            Text(
              'Keep this screen open until matching finishes.',
              textAlign: TextAlign.center,
              style: AppleText.caption(context),
            ),
          ],
        ),
      ),
    );
  }
}
