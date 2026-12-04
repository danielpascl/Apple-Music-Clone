import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/collection.dart';
import '../../models/home_feed.dart';
import '../../models/song.dart';
import '../../services/app_settings.dart';
import '../../services/yt_music_api.dart';
import '../../services/player_controller.dart';
import '../apple_theme.dart';
import '../nav.dart';
import '../widgets/shelves.dart';
import '../widgets/track_row.dart';
import 'now_playing.dart';

class NewScreen extends StatefulWidget {
  const NewScreen({super.key});

  @override
  State<NewScreen> createState() => _NewScreenState();
}

class _NewScreenState extends State<NewScreen> {
  late Future<NewFeed> _feed;
  String? _region;

  @override
  void initState() {
    super.initState();
    _feed = context.read<YtMusicApi>().getNewFeed();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A market switch invalidates everything on this tab.
    final region = context.watch<AppSettings>().region;
    if (_region == null) {
      _region = region;
    } else if (_region != region) {
      _region = region;
      _feed = context.read<YtMusicApi>().getNewFeed();
    }
  }

  Future<void> _reload() async {
    setState(() => _feed = context.read<YtMusicApi>().getNewFeed());
    await _feed.catchError((_) => const NewFeed());
  }

  void _play(Collection collection) {
    // Preview first: the page names every song, then plays from there.
    openCollection(context, collection);
  }

  void _playSong(Song song, List<Song> queue) {
    context.read<PlayerController>().playSong(song, queue: queue);
    openNowPlaying(context);
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: AppleColors.backgroundOf(context),
      child: CustomScrollView(
        slivers: [
          CupertinoSliverNavigationBar(
            largeTitle: const Text('New'),
            backgroundColor: AppleColors.backgroundOf(context),
            border: null,
          ),
          CupertinoSliverRefreshControl(onRefresh: _reload),
          SliverToBoxAdapter(
            child: FutureBuilder<NewFeed>(
              future: _feed,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 120),
                    child: Center(
                      child: CupertinoActivityIndicator(radius: 12),
                    ),
                  );
                }
                if (snapshot.hasError || !snapshot.hasData) {
                  return StateMessage(
                    icon: CupertinoIcons.wifi_exclamationmark,
                    title: 'Couldn\'t load new music',
                    message: 'Check your connection and try again.',
                    onRetry: _reload,
                  );
                }
                final feed = snapshot.data!;
                if (feed.isEmpty) {
                  return StateMessage(
                    icon: CupertinoIcons.sparkles,
                    title: 'Nothing new right now',
                    onRetry: _reload,
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CollectionShelf(
                      title: 'New Albums',
                      items: feed.albums,
                      onTap: _play,
                      cardSize: 168,
                    ),
                    if (feed.singles.isNotEmpty) ...[
                      const ShelfHeader(title: 'Freshly Charting'),
                      for (var i = 0; i < feed.singles.take(10).length; i++)
                        TrackRow(
                          song: feed.singles[i],
                          index: i + 1,
                          showArt: false,
                          onTap: () => _playSong(feed.singles[i], feed.singles),
                        ),
                    ],
                    CollectionShelf(
                      title: 'Charts',
                      items: feed.charts,
                      onTap: _play,
                    ),
                    CollectionShelf(
                      title: 'Genre Charts',
                      items: feed.playlists,
                      onTap: _play,
                    ),
                    SizedBox(height: context.overlayInset + 24),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
