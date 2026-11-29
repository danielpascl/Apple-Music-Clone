import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/collection.dart';
import '../../models/song.dart';
import '../../services/search_history.dart';
import '../../services/search_router.dart';
import '../../services/yt_music_api.dart';
import '../../services/player_controller.dart';
import '../apple_theme.dart';
import '../nav.dart';
import '../widgets/aria_dialog.dart';
import '../widgets/download_button.dart';
import '../widgets/shelves.dart';
import '../widgets/track_row.dart';
import 'moods_screen.dart';
import 'now_playing.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  int _requestId = 0;

  SearchResults? _results;
  bool _loading = false;
  String? _error;
  String _query = '';

  SearchRouter? _router;
  int _handledRequest = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final router = context.read<SearchRouter>();
    if (identical(router, _router)) return;
    _router?.removeListener(_onSearchRequest);
    _router = router..addListener(_onSearchRequest);
    // A request can arrive before this tab is first built, so pick it up once
    // the frame that built it has settled.
    WidgetsBinding.instance.addPostFrameCallback((_) => _onSearchRequest());
  }

  @override
  void dispose() {
    _router?.removeListener(_onSearchRequest);
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onSearchRequest() {
    final router = _router;
    if (router == null || !mounted) return;
    final query = router.query;
    if (query == null || router.requestId == _handledRequest) return;
    _handledRequest = router.requestId;
    _searchFor(query);
  }

  void _searchFor(String query) {
    _debounce?.cancel();
    _controller.text = query;
    _controller.selection = TextSelection.collapsed(offset: query.length);
    // Tapping an artist already on screen asks for the query that produced
    // them; refetching it would only flash the spinner.
    if (query == _query && _results != null && _error == null) return;
    setState(() {
      _query = query;
      _results = null;
    });
    _run(query);
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final query = value.trim();
    if (query.isEmpty) {
      setState(() {
        _query = '';
        _results = null;
        _loading = false;
        _error = null;
      });
      return;
    }
    setState(() => _query = query);
    _debounce = Timer(const Duration(milliseconds: 380), () => _run(query));
  }

  Future<void> _run(String query) async {
    final id = ++_requestId;
    setState(() {
      _loading = true;
      _error = null;
    });
    SearchResults? results;
    String? error;
    try {
      results = await context.read<YtMusicApi>().searchAll(query);
    } catch (e) {
      error = 'Search failed. Check your connection.';
    }
    if (!mounted || id != _requestId) return;
    setState(() {
      _results = results;
      _error = error;
      _loading = false;
    });
  }

  void _playSong(Song song, List<Song> queue) {
    _remember();
    context.read<PlayerController>().playMix(
      song,
      source: queue,
      label: _query.isEmpty ? null : _query,
    );
    openNowPlaying(context);
  }

  /// Records the term behind the current results.
  ///
  /// Only called from deliberate actions — pressing Enter, picking a result —
  /// so the history holds real searches rather than every debounced prefix.
  void _remember() {
    final query = _query.trim();
    if (query.isEmpty) return;
    context.read<SearchHistory>().add(query);
  }

  void _songActions(Song song, List<Song> queue) {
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
              _playSong(song, queue);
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

  @override
  Widget build(BuildContext context) {
    final results = _results;

    return CupertinoPageScaffold(
      backgroundColor: AppleColors.backgroundOf(context),
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text('Search', style: AppleText.largeTitle(context)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
              child: CupertinoSearchTextField(
                controller: _controller,
                onChanged: _onChanged,
                onSubmitted: (v) {
                  _debounce?.cancel();
                  final query = v.trim();
                  if (query.isEmpty) return;
                  // A submitted term is a finished search, so it is worth
                  // keeping even before any result is opened.
                  context.read<SearchHistory>().add(query);
                  _run(query);
                },
                placeholder: 'Artists, Songs, Lyrics, and More',
                backgroundColor: AppleColors.fillOf(context),
                borderRadius: BorderRadius.circular(10),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
              ),
            ),
            Expanded(child: _buildBody(results)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(SearchResults? results) {
    if (_query.isEmpty) {
      return _SearchLanding(
        onOpenCollection: (c) {
          _remember();
          openCollection(context, c);
        },
        onSearch: (query) => _searchFor(query),
      );
    }
    if (_loading && results == null) {
      return const Center(child: CupertinoActivityIndicator(radius: 12));
    }
    if (_error != null) {
      return StateMessage(
        icon: CupertinoIcons.wifi_exclamationmark,
        title: 'Search failed',
        message: _error,
        onRetry: () => _run(_query),
      );
    }
    if (results == null || results.isEmpty) {
      return StateMessage(
        icon: CupertinoIcons.search,
        title: 'No results for "$_query"',
        message: 'Try a different spelling or a broader term.',
      );
    }

    // A single malformed row must never take the whole tab down to a grey
    // screen, so the result tree is built behind a guard.
    try {
      return _buildResults(results);
    } catch (_) {
      return StateMessage(
        icon: CupertinoIcons.exclamationmark_triangle,
        title: 'Couldn\'t show these results',
        message: 'Pull the query again or try a different term.',
        onRetry: () => _run(_query),
      );
    }
  }

  Widget _buildResults(SearchResults results) {
    final songs = results.songs.take(8).toList();
    return ListView(
      padding: EdgeInsets.only(bottom: context.overlayInset + 24),
      children: [
        if (results.artists.isNotEmpty)
          ArtistShelf(
            title: 'Artists',
            artists: results.artists,
            size: 112,
            onTap: (artist) {
              _remember();
              openArtist(context, artist);
            },
          ),
        if (songs.isNotEmpty) ...[
          const ShelfHeader(title: 'Songs'),
          for (var i = 0; i < songs.length; i++)
            TrackRow(
              song: songs[i],
              onTap: () => _playSong(songs[i], results.songs),
              trailing: DownloadBadge(song: songs[i]),
              onMore: () => _songActions(songs[i], results.songs),
            ),
        ],
        CollectionShelf(
          title: 'Albums',
          items: results.albums,
          onTap: (c) {
            _remember();
            openCollection(context, c);
          },
        ),
        CollectionShelf(
          title: 'Podcasts',
          items: results.podcasts,
          onTap: (c) {
            _remember();
            openCollection(context, c);
          },
        ),
        CollectionShelf(
          title: 'Playlists',
          items: results.playlists,
          onTap: (c) {
            _remember();
            openCollection(context, c);
          },
        ),
      ],
    );
  }
}

class _SearchLanding extends StatelessWidget {
  const _SearchLanding({
    required this.onOpenCollection,
    required this.onSearch,
  });

  final void Function(Collection) onOpenCollection;
  final void Function(String) onSearch;

  /// Tile label → genre chart name (see [YtMusicApi.genreCard]).
  static const _genres = <(String, String, IconData, Color)>[
    ('Pop', 'Pop', CupertinoIcons.music_mic, Color(0xFFE8564B)),
    ('Hip-Hop', 'Hip-hop', CupertinoIcons.mic_fill, Color(0xFF3B4C8C)),
    ('Rock', 'Rock', CupertinoIcons.guitars, Color(0xFF6B4C3B)),
    (
      'Country',
      'Country & Americana',
      CupertinoIcons.sun_max_fill,
      Color(0xFFA8762B),
    ),
    (
      'Indie',
      'Indie & alternative',
      CupertinoIcons.moon_stars,
      Color(0xFF8A6A2F),
    ),
    (
      'Workout',
      'Dance & electronic',
      CupertinoIcons.flame_fill,
      Color(0xFFC4553B),
    ),
    ('Chill', 'Jazz', CupertinoIcons.cloud_fill, Color(0xFF4A7A9B)),
    ('Party', 'Latin', CupertinoIcons.sparkles, Color(0xFF7B4C9B)),
  ];

  void _open(BuildContext context, String chartName) {
    final card = context.read<YtMusicApi>().genreCard(chartName);
    if (card != null) {
      onOpenCollection(card);
      return;
    }
    showAriaDialog<void>(
      context: context,
      title: 'Not available',
      message: '$chartName isn\'t available right now. Try again later.',
      actions: [AriaDialogAction(label: 'OK')],
    );
  }

  @override
  Widget build(BuildContext context) {
    final history = context.watch<SearchHistory>();
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 120),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (history.entries.isNotEmpty) ...[
            _HistorySection(history: history, onSearch: onSearch),
            const SizedBox(height: 22),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  'Browse Categories',
                  style: AppleText.title2(context),
                ),
              ),
              CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                pressedOpacity: 0.4,
                onPressed: () => Navigator.of(context).push(
                  CupertinoPageRoute<void>(builder: (_) => const MoodsScreen()),
                ),
                child: Text(
                  'See All',
                  style: AppleText.subhead(context).copyWith(
                    color: AppleColors.brandOf(context),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 2.1,
            children: [
              for (final genre in _genres)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _open(context, genre.$2),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: genre.$4,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Stack(
                      children: [
                        Align(
                          alignment: Alignment.bottomRight,
                          child: Transform.rotate(
                            angle: 0.4,
                            child: Icon(
                              genre.$3,
                              size: 34,
                              color: const Color(
                                0xFFFFFFFF,
                              ).withValues(alpha: 0.35),
                            ),
                          ),
                        ),
                        Text(
                          genre.$1,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFFFFFFF),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Recent terms, newest first, tappable to run again.
///
/// Deliberately flat and text-only: the point is to retype nothing, so every row
/// is one tap and the clear affordance is a single small button rather than a
/// menu.
class _HistorySection extends StatelessWidget {
  const _HistorySection({required this.history, required this.onSearch});

  final SearchHistory history;
  final void Function(String) onSearch;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text('Recent Searches', style: AppleText.title2(context)),
            ),
            CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: Size.zero,
              pressedOpacity: 0.4,
              onPressed: history.clear,
              child: Text(
                'Clear',
                style: AppleText.subhead(context).copyWith(
                  color: AppleColors.brandOf(context),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        for (final entry in history.entries)
          _HistoryRow(
            label: entry,
            onTap: () => onSearch(entry),
            onRemove: () => history.remove(entry),
          ),
      ],
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    required this.label,
    required this.onTap,
    required this.onRemove,
  });

  final String label;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: EdgeInsets.zero,
      pressedOpacity: 0.5,
      onPressed: onTap,
      child: SizedBox(
        height: 42,
        child: Row(
          children: [
            Icon(
              CupertinoIcons.clock,
              size: 17,
              color: AppleColors.tertiaryLabelOf(context),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppleText.body(context),
              ),
            ),
            CupertinoButton(
              padding: const EdgeInsets.only(left: 10),
              minimumSize: Size.zero,
              pressedOpacity: 0.4,
              onPressed: onRemove,
              child: Icon(
                CupertinoIcons.xmark,
                size: 15,
                color: AppleColors.tertiaryLabelOf(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
