import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/song.dart';
import '../../services/library_store.dart';
import '../../services/listen_stats.dart';
import '../../services/player_controller.dart';
import '../apple_theme.dart';
import '../nav.dart';
import '../widgets/aria_dialog.dart';
import '../widgets/artwork.dart';
import 'now_playing.dart';

/// "Aria Wrapped": what the listener actually played, built entirely from
/// [ListenStats] so it works with no network at all.
class ListeningScreen extends StatelessWidget {
  const ListeningScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final stats = context.watch<ListenStats>();

    return CupertinoPageScaffold(
      backgroundColor: AppleColors.groupedOf(context),
      child: CustomScrollView(
        slivers: [
          CupertinoSliverNavigationBar(
            largeTitle: const Text('Listening'),
            backgroundColor: AppleColors.groupedOf(context),
            border: null,
            trailing: stats.hasHistory
                ? CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(34, 34),
                    onPressed: () => _confirmReset(context),
                    child: Icon(
                      CupertinoIcons.trash,
                      size: 20,
                      color: AppleColors.brandOf(context),
                    ),
                  )
                : null,
          ),
          if (!stats.hasHistory)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: StateMessage(
                icon: CupertinoIcons.chart_bar,
                title: 'Nothing to recap yet',
                message:
                    'Play a song for twenty seconds and it starts counting '
                    'towards your history.',
              ),
            )
          else
            SliverToBoxAdapter(child: _Body(stats: stats)),
        ],
      ),
    );
  }

  Future<void> _confirmReset(BuildContext context) async {
    final stats = context.read<ListenStats>();
    final confirmed = await showAriaDialog<bool>(
      context: context,
      title: 'Clear Listening History?',
      message:
          'Your plays, minutes and streaks are forgotten. This cannot be undone.',
      actions: [
        AriaDialogAction(
          label: 'Cancel',
          onPressed: (dialogContext) => Navigator.of(dialogContext).pop(false),
        ),
        AriaDialogAction(
          label: 'Clear',
          isDestructiveAction: true,
          onPressed: (dialogContext) => Navigator.of(dialogContext).pop(true),
        ),
      ],
    );
    if (confirmed == true) await stats.clear();
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.stats});

  final ListenStats stats;

  @override
  Widget build(BuildContext context) {
    final artists = stats.topArtists(6);
    final songs = stats.topSongs(10);
    final albums = stats.topAlbums(6);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: _SummaryCard(stats: stats),
        ),
        const _SectionTitle('Last 7 Days'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _WeekChart(days: stats.recentDays(7)),
        ),
        if (artists.isNotEmpty) ...[
          const _SectionTitle('Top Artists'),
          SizedBox(
            height: 150,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: artists.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, i) =>
                  _ArtistCard(stat: artists[i], rank: i + 1),
            ),
          ),
        ],
        if (songs.isNotEmpty) ...[
          const _SectionTitle('Top Songs'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              decoration: BoxDecoration(
                color: AppleColors.elevatedOf(context),
                borderRadius: BorderRadius.circular(12),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (var i = 0; i < songs.length; i++) ...[
                    if (i > 0) const Hairline(indent: 16),
                    _SongRow(
                      stat: songs[i],
                      rank: i + 1,
                      onTap: () => _play(context, songs[i].song, [
                        for (final s in songs) s.song,
                      ]),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
        if (albums.isNotEmpty) ...[
          const _SectionTitle('Top Albums'),
          for (final album in albums)
            _AlbumRow(
              stat: album,
              onTap: () {
                final songs = _albumSongs(context, album.title);
                if (songs.isEmpty) return;
                _play(context, songs.first, songs);
              },
            ),
        ],
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text(
            'A song counts once it has played for twenty seconds, and only '
            'time actually spent listening is added.',
            textAlign: TextAlign.center,
            style: AppleText.caption(context),
          ),
        ),
        SizedBox(height: context.overlayInset + 24),
      ],
    );
  }

  /// Songs from the same album that already exist in the history, so an album
  /// tap never has to touch the catalogue.
  List<Song> _albumSongs(BuildContext context, String album) {
    final lib = context.read<LibraryStore>();
    final seen = <String>{};
    final out = <Song>[];
    for (final entry in lib.recents) {
      if (entry.album == album && seen.add(entry.id)) out.add(entry);
    }
    if (out.isEmpty) {
      for (final entry in lib.favourites) {
        if (entry.album == album && seen.add(entry.id)) out.add(entry);
      }
    }
    return out;
  }

  void _play(BuildContext context, Song song, List<Song> queue) {
    context.read<PlayerController>().playSong(song, queue: queue);
    openNowPlaying(context);
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 24, 16, 10),
    child: Text(text, style: AppleText.title3(context)),
  );
}

/// The headline numbers: total time, plays, streak.
class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.stats});

  final ListenStats stats;

  @override
  Widget build(BuildContext context) {
    final brand = AppleColors.brandOf(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            brand.withValues(alpha: 0.92),
            brand.withValues(alpha: 0.62),
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Your Listening',
            style: AppleText.subhead(
              context,
            ).copyWith(color: const Color(0xCCFFFFFF)),
          ),
          const SizedBox(height: 4),
          Text(
            listeningLabel(stats.totalListened),
            style: AppleText.title(
              context,
            ).copyWith(color: const Color(0xFFFFFFFF), fontSize: 34),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _Metric(
                value: countLabel(stats.plays),
                label: stats.plays == 1 ? 'play' : 'plays',
              ),
              _Metric(
                value: countLabel(stats.daysListened),
                label: stats.daysListened == 1 ? 'day' : 'days',
              ),
              _Metric(
                value: '${stats.currentStreak}',
                label: 'day streak',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: AppleText.title3(
              context,
            ).copyWith(color: const Color(0xFFFFFFFF)),
          ),
          Text(
            label,
            style: AppleText.caption(
              context,
            ).copyWith(color: const Color(0xCCFFFFFF)),
          ),
        ],
      ),
    );
  }
}

/// A seven-bar chart of the last week. Bars are relative to the busiest day so
/// a light week still reads clearly.
class _WeekChart extends StatelessWidget {
  const _WeekChart({required this.days});

  final List<DayStat> days;

  static const _weekdays = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

  @override
  Widget build(BuildContext context) {
    final peak = days.fold<int>(
      0,
      (max, day) => day.listened.inMilliseconds > max
          ? day.listened.inMilliseconds
          : max,
    );
    final brand = AppleColors.brandOf(context);

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 12),
      decoration: BoxDecoration(
        color: AppleColors.elevatedOf(context),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          SizedBox(
            height: 96,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final day in days)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.bottomCenter,
                              child: FractionallySizedBox(
                                heightFactor: peak == 0
                                    ? 0
                                    : (day.listened.inMilliseconds / peak)
                                          .clamp(0.04, 1.0),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: day.listened.inMilliseconds == 0
                                        ? AppleColors.fillOf(context)
                                        : brand,
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _weekdays[day.day.weekday - 1],
                            style: AppleText.caption2(context),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '${listeningLabel(Duration(milliseconds: peak))} on your busiest '
              'day',
              style: AppleText.caption(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _ArtistCard extends StatelessWidget {
  const _ArtistCard({required this.stat, required this.rank});

  final ArtistStat stat;
  final int rank;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 96,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            children: [
              ArtistAvatar(imageUrl: stat.imageUrl, size: 84),
              Positioned(
                left: 0,
                top: 0,
                child: Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppleColors.brandOf(context),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: AppleColors.groupedOf(context),
                      width: 2,
                    ),
                  ),
                  child: Text(
                    '$rank',
                    style: const TextStyle(
                      color: Color(0xFFFFFFFF),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            stat.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: AppleText.footnote(
              context,
            ).copyWith(color: AppleColors.labelOf(context)),
          ),
          Text(
            listeningLabel(stat.listened),
            maxLines: 1,
            style: AppleText.caption2(context),
          ),
        ],
      ),
    );
  }
}

class _SongRow extends StatelessWidget {
  const _SongRow({required this.stat, required this.rank, required this.onTap});

  final SongStat stat;
  final int rank;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final song = stat.song;
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: Size.zero,
      pressedOpacity: 0.6,
      onPressed: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
        child: Row(
          children: [
            SizedBox(
              width: 20,
              child: Text(
                '$rank',
                style: AppleText.subhead(context),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(width: 10),
            AlbumArt(imageUrl: song.imageUrl, size: 44, radius: 6),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppleText.body(
                      context,
                    ).copyWith(color: AppleColors.labelOf(context)),
                  ),
                  Text(
                    song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppleText.footnote(context),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${stat.plays}\u00d7',
              style: AppleText.caption(context),
            ),
          ],
        ),
      ),
    );
  }
}

class _AlbumRow extends StatelessWidget {
  const _AlbumRow({required this.stat, required this.onTap});

  final AlbumStat stat;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: EdgeInsets.zero,
      pressedOpacity: 0.6,
      onPressed: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            AlbumArt(imageUrl: stat.imageUrl, size: 52, radius: 6),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    stat.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppleText.body(
                      context,
                    ).copyWith(color: AppleColors.labelOf(context)),
                  ),
                  Text(
                    stat.artist.isEmpty
                        ? listeningLabel(stat.listened)
                        : '${stat.artist} \u00b7 ${listeningLabel(stat.listened)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppleText.footnote(context),
                  ),
                ],
              ),
            ),
            Icon(
              CupertinoIcons.play_circle,
              size: 24,
              color: AppleColors.brandOf(context),
            ),
          ],
        ),
      ),
    );
  }
}

/// Small inline row for the Library screen: minutes plus a chevron.
class ListeningSummaryRow extends StatelessWidget {
  const ListeningSummaryRow({super.key});

  @override
  Widget build(BuildContext context) {
    final stats = context.watch<ListenStats>();
    return CupertinoButton(
      padding: EdgeInsets.zero,
      pressedOpacity: 0.5,
      onPressed: () => Navigator.of(context).push(
        CupertinoPageRoute<void>(builder: (_) => const ListeningScreen()),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: AppleColors.brandOf(context).withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(7),
              ),
              alignment: Alignment.center,
              child: Icon(
                CupertinoIcons.chart_bar_alt_fill,
                size: 17,
                color: AppleColors.brandOf(context),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Listening',
                style: AppleText.body(context),
              ),
            ),
            Text(
              stats.hasHistory ? listeningLabel(stats.totalListened) : '—',
              style: AppleText.subhead(context),
            ),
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
