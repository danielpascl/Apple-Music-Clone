import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/mood_genre.dart';
import '../../models/song.dart';
import '../../services/player_controller.dart';
import '../../services/yt_music_api.dart';
import '../apple_theme.dart';
import '../nav.dart';
import '../widgets/shelves.dart';
import '../widgets/track_row.dart';
import 'now_playing.dart';

/// The "Moods & genres" hub, as published by the catalogue.
///
/// The tiles change every few weeks (Hanukkah comes and goes), so the grid is
/// read live rather than hard-coded like the eight shortcuts on Search are.
class MoodsScreen extends StatefulWidget {
  const MoodsScreen({super.key});

  @override
  State<MoodsScreen> createState() => _MoodsScreenState();
}

class _MoodsScreenState extends State<MoodsScreen> {
  List<MoodGenre> _tiles = const [];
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
      final tiles = await context.read<YtMusicApi>().getMoodsAndGenres();
      if (!mounted) return;
      setState(() {
        _tiles = tiles;
        _loading = false;
        _error = tiles.isEmpty ? 'Couldn\'t load categories.' : null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Couldn\'t load categories.';
      });
    }
  }

  /// Keeps the catalogue's own grouping and order ("Moods & moments" first).
  Map<String, List<MoodGenre>> get _groups {
    final out = <String, List<MoodGenre>>{};
    for (final tile in _tiles) {
      (out[tile.group] ??= <MoodGenre>[]).add(tile);
    }
    return out;
  }

  void _open(MoodGenre tile) {
    Navigator.of(context).push(
      CupertinoPageRoute<void>(builder: (_) => MoodGenreScreen(tile: tile)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: AppleColors.backgroundOf(context),
      child: CustomScrollView(
        slivers: [
          const CupertinoSliverNavigationBar(
            backgroundColor: Color(0x00000000),
            border: null,
            previousPageTitle: 'Search',
            largeTitle: Text('Browse'),
          ),
          if (_loading)
            const SliverFillRemaining(
              child: Center(child: CupertinoActivityIndicator(radius: 12)),
            )
          else if (_error != null)
            SliverFillRemaining(
              child: StateMessage(
                icon: CupertinoIcons.wifi_exclamationmark,
                title: _error!,
                onRetry: _load,
              ),
            )
          else
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final entry in _groups.entries)
                    if (entry.value.isNotEmpty)
                      _Group(
                        title: entry.key,
                        tiles: entry.value,
                        onTap: _open,
                      ),
                  SizedBox(height: context.overlayInset + 24),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.title, required this.tiles, required this.onTap});

  final String title;
  final List<MoodGenre> tiles;
  final void Function(MoodGenre) onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title.isNotEmpty)
          ShelfHeader(
            title: title,
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 10),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 2.1,
            children: [
              for (final tile in tiles)
                _Tile(tile: tile, onTap: () => onTap(tile)),
            ],
          ),
        ),
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.tile, required this.onTap});

  final MoodGenre tile;
  final VoidCallback onTap;

  /// The catalogue publishes an ARGB stripe colour per tile; tiles without one
  /// fall back to the app tint so the grid never renders transparent boxes.
  Color _base(BuildContext context) =>
      tile.hasColor ? Color(tile.color) : AppleColors.brandOf(context);

  @override
  Widget build(BuildContext context) {
    final base = _base(context);
    // Several accents are pale yellows and greens, so the label flips to black
    // rather than assuming white-on-colour is readable.
    final onBase = base.computeLuminance() > 0.55
        ? const Color(0xFF1C1C1E)
        : const Color(0xFFFFFFFF);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: base,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Stack(
          children: [
            Align(
              alignment: Alignment.bottomRight,
              child: Transform.rotate(
                angle: 0.4,
                child: Icon(
                  _iconFor(tile.name),
                  size: 34,
                  color: onBase.withValues(alpha: 0.35),
                ),
              ),
            ),
            Text(
              tile.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: onBase,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static IconData _iconFor(String name) => switch (name.toLowerCase()) {
    'chill' => CupertinoIcons.cloud_fill,
    'commute' => CupertinoIcons.car_fill,
    'energize' => CupertinoIcons.bolt_fill,
    'feel good' => CupertinoIcons.smiley_fill,
    'focus' => CupertinoIcons.time_solid,
    'gaming' => CupertinoIcons.game_controller,
    'hanukkah' => CupertinoIcons.gift_fill,
    'party' => CupertinoIcons.sparkles,
    'romance' => CupertinoIcons.heart_fill,
    'sad' => CupertinoIcons.drop_fill,
    'sleep' => CupertinoIcons.moon_fill,
    'workout' => CupertinoIcons.flame_fill,
    'hip-hop' => CupertinoIcons.mic_fill,
    'k-pop' || 'j-pop' || 'pop' => CupertinoIcons.music_mic,
    'rock' || 'metal' => CupertinoIcons.guitars,
    'country & americana' => CupertinoIcons.sun_max_fill,
    'indie & alternative' => CupertinoIcons.moon_stars,
    'dance & electronic' => CupertinoIcons.bolt_fill,
    'latin' || 'reggae & caribbean' => CupertinoIcons.flame,
    'soundtracks & musicals' => CupertinoIcons.film_fill,
    'decades' => CupertinoIcons.clock_fill,
    _ => CupertinoIcons.music_note,
  };
}

/// One mood or genre. Genre pages lead with playable songs, mood pages are
/// made of playlist shelves only.
class MoodGenreScreen extends StatefulWidget {
  const MoodGenreScreen({super.key, required this.tile});

  final MoodGenre tile;

  @override
  State<MoodGenreScreen> createState() => _MoodGenreScreenState();
}

class _MoodGenreScreenState extends State<MoodGenreScreen> {
  MoodGenrePage? _page;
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
      final page = await context.read<YtMusicApi>().getMoodGenrePage(
        widget.tile,
      );
      if (!mounted) return;
      setState(() {
        _page = page.isEmpty ? null : page;
        _loading = false;
        _error = page.isEmpty ? 'Nothing here right now.' : null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _page = null;
        _loading = false;
        _error = 'Couldn\'t load ${widget.tile.name}.';
      });
    }
  }

  void _play(List<Song> songs, {bool shuffled = false}) {
    if (songs.isEmpty) return;
    final queue = List<Song>.of(songs);
    final first = shuffled ? (queue..shuffle()).first : queue.first;
    context.read<PlayerController>().playSong(
      first,
      queue: queue,
      label: widget.tile.name,
      shuffle: shuffled ? true : null,
    );
    openNowPlaying(context);
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    final accent = widget.tile.hasColor
        ? Color(widget.tile.color)
        : AppleColors.brandOf(context);
    final songs = page?.songs ?? const <Song>[];

    return CupertinoPageScaffold(
      backgroundColor: AppleColors.backgroundOf(context),
      child: CustomScrollView(
        slivers: [
          CupertinoSliverNavigationBar(
            // A translucent bar keeps the accent wash behind the title instead
            // of cutting it off with a flat band.
            backgroundColor: accent.withValues(
              alpha: context.isDark ? 0.55 : 0.30,
            ),
            border: null,
            previousPageTitle: 'Browse',
            largeTitle: Text(widget.tile.name),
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
          else if (page != null) ...[
            SliverToBoxAdapter(
              child: _PageHeader(
                accent: accent,
                subtitle: songs.isNotEmpty
                    ? '${songs.length} ${songs.length == 1 ? 'song' : 'songs'}'
                    : '${page.shelves.length} '
                          '${page.shelves.length == 1 ? 'collection' : 'collections'}',
                onPlay: songs.isEmpty ? null : () => _play(songs),
                onShuffle: songs.isEmpty
                    ? null
                    : () => _play(songs, shuffled: true),
              ),
            ),
            if (songs.isNotEmpty) ...[
              const SliverToBoxAdapter(child: ShelfHeader(title: 'Songs')),
              SliverList.builder(
                itemCount: songs.length,
                itemBuilder: (context, i) => TrackRow(
                  song: songs[i],
                  index: i + 1,
                  showArt: false,
                  isCurrent: context.watch<PlayerController>().isCurrent(
                    songs[i],
                  ),
                  onTap: () => _play(songs.sublist(i) + songs.sublist(0, i)),
                ),
              ),
            ],
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final shelf in page.shelves)
                    CollectionShelf(
                      title: shelf.title.isEmpty ? null : shelf.title,
                      items: shelf.items,
                      onTap: (c) => openCollection(context, c),
                    ),
                  SizedBox(height: context.overlayInset + 24),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PageHeader extends StatelessWidget {
  const _PageHeader({
    required this.accent,
    required this.subtitle,
    this.onPlay,
    this.onShuffle,
  });

  final Color accent;
  final String subtitle;
  final VoidCallback? onPlay;
  final VoidCallback? onShuffle;

  @override
  Widget build(BuildContext context) {
    final bg = AppleColors.backgroundOf(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            accent.withValues(alpha: context.isDark ? 0.55 : 0.30),
            accent.withValues(alpha: 0),
            bg,
          ],
          stops: const [0, 0.7, 1],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(subtitle, style: AppleText.subhead(context)),
          if (onPlay != null) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                _ShufflePill(onTap: onShuffle!),
                const SizedBox(width: 12),
                Expanded(child: _PlayPill(onTap: onPlay!)),
              ],
            ),
          ],
        ],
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

class _ShufflePill extends StatelessWidget {
  const _ShufflePill({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => CupertinoButton(
    padding: EdgeInsets.zero,
    minimumSize: const Size(46, 46),
    pressedOpacity: 0.5,
    onPressed: onTap,
    child: Semantics(
      label: 'Shuffle',
      button: true,
      child: Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: AppleColors.fillOf(context),
        ),
        alignment: Alignment.center,
        child: Icon(
          CupertinoIcons.shuffle,
          size: 20,
          color: AppleColors.brandOf(context),
        ),
      ),
    ),
  );
}
