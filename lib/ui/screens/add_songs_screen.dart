import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/collection.dart';
import '../../models/song.dart';
import '../../services/library_store.dart';
import '../../services/yt_music_api.dart';
import '../apple_theme.dart';
import '../widgets/track_row.dart';

/// Opens the "Add Songs" flow for [collection].
///
/// A playlist's own track list comes from the catalogue and cannot be edited
/// there, so anything added here lands in [LibraryStore]'s per-playlist overlay
/// and is merged back in when the playlist is read.
Future<bool> showAddSongs(BuildContext context, Collection collection) async {
  final added = await Navigator.of(context).push<bool>(
    CupertinoPageRoute<bool>(
      fullscreenDialog: true,
      builder: (_) => AddSongsScreen(collection: collection),
    ),
  );
  return added ?? false;
}

class AddSongsScreen extends StatefulWidget {
  const AddSongsScreen({super.key, required this.collection});

  final Collection collection;

  @override
  State<AddSongsScreen> createState() => _AddSongsScreenState();
}

class _AddSongsScreenState extends State<AddSongsScreen> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;

  late final List<Collection> _genres;
  List<Song> _suggested = const [];
  List<Song> _results = const [];
  List<Song> _genreSongs = const [];

  Collection? _genre;
  bool _loadingSuggested = true;
  bool _loadingResults = false;
  bool _loadingGenre = false;
  int _added = 0;

  String get _query => _controller.text.trim();

  /// Ids the playlist already carries, so a suggestion can be shown as taken.
  late final Set<String> _existing = {
    for (final song in widget.collection.songs) song.id,
  };

  @override
  void initState() {
    super.initState();
    _genres = context.read<YtMusicApi>().getGenreCharts();
    _loadSuggested();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _loadSuggested() async {
    try {
      final songs = await context.read<YtMusicApi>().getTrending(limit: 30);
      if (!mounted) return;
      setState(() {
        _suggested = songs;
        _loadingSuggested = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingSuggested = false);
    }
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final query = value.trim();
    if (query.isEmpty) {
      setState(() {
        _results = const [];
        _loadingResults = false;
      });
      return;
    }
    setState(() => _loadingResults = true);
    _debounce = Timer(const Duration(milliseconds: 350), () => _run(query));
  }

  Future<void> _run(String query) async {
    try {
      final songs = await context.read<YtMusicApi>().searchSongs(query);
      if (!mounted || _query != query) return;
      setState(() {
        _results = songs;
        _loadingResults = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _results = const [];
        _loadingResults = false;
      });
    }
  }

  Future<void> _pickGenre(Collection card) async {
    if (_genre?.id == card.id) {
      setState(() {
        _genre = null;
        _genreSongs = const [];
        _loadingGenre = false;
      });
      return;
    }
    setState(() {
      _genre = card;
      _genreSongs = const [];
      _loadingGenre = true;
    });
    final chart = await context.read<YtMusicApi>().getGenreChart(card);
    if (!mounted || _genre?.id != card.id) return;
    setState(() {
      _genreSongs = chart?.songs ?? const [];
      _loadingGenre = false;
    });
  }

  Future<void> _toggle(Song song) async {
    final library = context.read<LibraryStore>();
    if (_existing.contains(song.id)) return;
    if (library.hasExtraSong(widget.collection.id, song)) {
      await library.removeFromPlaylist(widget.collection.id, song);
      if (!mounted) return;
      setState(() => _added = _added > 0 ? _added - 1 : 0);
      return;
    }
    final ok = await library.addToPlaylist(widget.collection.id, song);
    if (!mounted || !ok) return;
    setState(() => _added += 1);
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryStore>();
    final searching = _query.isNotEmpty;
    final songs = searching
        ? _results
        : (_genre == null ? _suggested : _genreSongs);
    final loading = searching
        ? _loadingResults
        : (_genre == null ? _loadingSuggested : _loadingGenre);

    return CupertinoPageScaffold(
      backgroundColor: AppleColors.backgroundOf(context),
      navigationBar: CupertinoNavigationBar(
        backgroundColor: AppleColors.backgroundOf(context),
        border: null,
        middle: Text(
          _added == 0 ? 'Add Songs' : 'Add Songs · $_added added',
          style: AppleText.headline(context),
        ),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: const Size(44, 32),
          onPressed: () => Navigator.of(context).pop(_added > 0),
          child: Text(
            'Done',
            style: AppleText.callout(context).copyWith(
              color: AppleColors.brandOf(context),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: CupertinoSearchTextField(
                  controller: _controller,
                  focusNode: _focus,
                  onChanged: _onQueryChanged,
                  onSubmitted: (value) {
                    _debounce?.cancel();
                    final query = value.trim();
                    if (query.isEmpty) return;
                    setState(() => _loadingResults = true);
                    _run(query);
                  },
                  placeholder: 'Songs, artists, albums',
                  backgroundColor: AppleColors.fillOf(context),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            if (!searching) ...[
              SliverToBoxAdapter(
                child: _GenreStrip(
                  genres: _genres,
                  selected: _genre,
                  onTap: _pickGenre,
                ),
              ),
              SliverToBoxAdapter(
                child: _SectionLabel(
                  title: _genre == null
                      ? 'Suggested for you'
                      : '${_genre!.title} picks',
                  trailing: _genre == null ? null : 'Clear',
                  onTrailing: _genre == null ? null : () => _pickGenre(_genre!),
                ),
              ),
            ],
            if (loading)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: CupertinoActivityIndicator(radius: 12)),
                ),
              )
            else if (songs.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _Empty(
                  searching: searching,
                  query: _query,
                  onClear: () {
                    _controller.clear();
                    setState(() {
                      _results = const [];
                      _loadingResults = false;
                    });
                  },
                ),
              )
            else
              SliverList.builder(
                itemCount: songs.length,
                itemBuilder: (context, i) {
                  final song = songs[i];
                  final inSource = _existing.contains(song.id);
                  final added = library.hasExtraSong(
                    widget.collection.id,
                    song,
                  );
                  return TrackRow(
                    song: song,
                    isCurrent: added,
                    onTap: () => _toggle(song),
                    trailing: _AddButton(
                      added: added,
                      locked: inSource,
                      onTap: () => _toggle(song),
                    ),
                  );
                },
              ),
            SliverToBoxAdapter(
              child: SizedBox(height: context.overlayInset + 24),
            ),
          ],
        ),
      ),
    );
  }
}

class _GenreStrip extends StatelessWidget {
  const _GenreStrip({
    required this.genres,
    required this.selected,
    required this.onTap,
  });

  final List<Collection> genres;
  final Collection? selected;
  final ValueChanged<Collection> onTap;

  @override
  Widget build(BuildContext context) {
    if (genres.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
        itemCount: genres.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final genre = genres[i];
          final isSelected = selected?.id == genre.id;
          return CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(0, 30),
            pressedOpacity: 0.6,
            onPressed: () => onTap(genre),
            child: Container(
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: isSelected
                    ? AppleColors.brandOf(context)
                    : AppleColors.fillOf(context),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Text(
                genre.title,
                style: AppleText.footnote(context).copyWith(
                  fontWeight: FontWeight.w600,
                  color: isSelected
                      ? CupertinoColors.white
                      : AppleColors.labelOf(context),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.title, this.trailing, this.onTrailing});

  final String title;
  final String? trailing;
  final VoidCallback? onTrailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
      child: Row(
        children: [
          Text(
            title.toUpperCase(),
            style: AppleText.caption2(context).copyWith(
              letterSpacing: 0.6,
              fontWeight: FontWeight.w600,
              color: AppleColors.secondaryLabelOf(context),
            ),
          ),
          const Spacer(),
          if (trailing != null)
            CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 24),
              onPressed: onTrailing,
              child: Text(
                trailing!,
                style: AppleText.caption(context).copyWith(
                  color: AppleColors.brandOf(context),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _AddButton extends StatelessWidget {
  const _AddButton({
    required this.added,
    required this.locked,
    required this.onTap,
  });

  final bool added;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (locked) {
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: Icon(
          CupertinoIcons.checkmark_circle,
          size: 20,
          color: AppleColors.quaternaryLabelOf(context),
        ),
      );
    }
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size(36, 36),
      pressedOpacity: 0.4,
      onPressed: onTap,
      child: Icon(
        added
            ? CupertinoIcons.checkmark_circle_fill
            : CupertinoIcons.plus_circle,
        size: 22,
        color: added
            ? AppleColors.brandOf(context)
            : AppleColors.tertiaryLabelOf(context),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({
    required this.searching,
    required this.query,
    required this.onClear,
  });

  final bool searching;
  final String query;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 40, 32, 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              searching
                  ? CupertinoIcons.search
                  : CupertinoIcons.music_note_list,
              size: 34,
              color: AppleColors.tertiaryLabelOf(context),
            ),
            const SizedBox(height: 12),
            Text(
              searching ? 'Nothing matches “$query”' : 'No suggestions yet',
              textAlign: TextAlign.center,
              style: AppleText.headline(context),
            ),
            const SizedBox(height: 6),
            Text(
              searching
                  ? 'Try a different title, artist or album.'
                  : 'Aria could not reach the catalogue. Pick a genre above '
                        'or search for a song.',
              textAlign: TextAlign.center,
              style: AppleText.footnote(
                context,
              ).copyWith(color: AppleColors.secondaryLabelOf(context)),
            ),
            if (searching) ...[
              const SizedBox(height: 14),
              CupertinoButton(
                padding: EdgeInsets.zero,
                onPressed: onClear,
                child: Text(
                  'Clear Search',
                  style: AppleText.callout(context).copyWith(
                    color: AppleColors.brandOf(context),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
