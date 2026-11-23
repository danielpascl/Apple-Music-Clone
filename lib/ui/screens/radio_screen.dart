import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../models/collection.dart';
import '../../services/yt_music_api.dart';
import '../../services/player_controller.dart';
import '../apple_theme.dart';
import '../nav.dart';
import '../widgets/shelves.dart';
import '../widgets/station_cover.dart';
import 'now_playing.dart';

/// Stations are generated on the fly: a station's title doubles as the seed
/// query, and playback resolves through the same search path as any other
/// collection.
class RadioScreen extends StatefulWidget {
  const RadioScreen({super.key});

  @override
  State<RadioScreen> createState() => _RadioScreenState();
}

class _RadioScreenState extends State<RadioScreen> {
  static const _fallbackSeeds = <(String, String)>[
    ('Pop Hits', 'pop hits'),
    ('Hip-Hop Central', 'hip hop hits'),
    ('Country Roads', 'country hits'),
    ('Rock Classics', 'classic rock'),
    ('Chill Acoustic', 'chill acoustic'),
    ('R&B Nights', 'r&b hits'),
  ];

  late Future<List<Collection>> _stations;

  @override
  void initState() {
    super.initState();
    _stations = _load();
  }

  Future<List<Collection>> _load() async {
    final api = context.read<YtMusicApi>();
    try {
      final feed = await api.getHomeFeed();
      if (feed.stations.isNotEmpty) return feed.stations;
    } catch (_) {
      // Fall through to the built-in seeds.
    }
    return [
      for (final seed in _fallbackSeeds)
        Collection(
          id: 'station:${seed.$2}',
          title: seed.$1,
          subtitle: 'Station',
          kind: CollectionKind.station,
          query: seed.$2,
        ),
    ];
  }

  void _play(Collection station) {
    context.read<PlayerController>().playCollection(
      Collection(
        id: station.id,
        title: station.title,
        subtitle: station.subtitle,
        imageUrl: station.imageUrl,
        kind: CollectionKind.station,
        query: station.stationQuery,
      ),
    );
    openNowPlaying(context);
  }

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      backgroundColor: AppleColors.backgroundOf(context),
      child: CustomScrollView(
        slivers: [
          CupertinoSliverNavigationBar(
            largeTitle: const Text('Radio'),
            backgroundColor: AppleColors.backgroundOf(context),
            border: null,
          ),
          SliverToBoxAdapter(
            child: FutureBuilder<List<Collection>>(
              future: _stations,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 120),
                    child: Center(
                      child: CupertinoActivityIndicator(radius: 12),
                    ),
                  );
                }
                final stations = snapshot.data ?? const <Collection>[];
                if (stations.isEmpty) {
                  return StateMessage(
                    icon: CupertinoIcons.dot_radiowaves_left_right,
                    title: 'No stations available',
                    onRetry: () => setState(() => _stations = _load()),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const ShelfHeader(
                      title: 'Stations',
                      subtitle: 'Endless mixes built from what you like.',
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: GridView.count(
                        crossAxisCount: 2,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        childAspectRatio: 1.55,
                        children: [
                          for (final station in stations)
                            _StationCard(
                              station: station,
                              onTap: () => _play(station),
                            ),
                        ],
                      ),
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

class _StationCard extends StatelessWidget {
  const _StationCard({required this.station, required this.onTap});

  final Collection station;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: stationGradient(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(
              CupertinoIcons.dot_radiowaves_left_right,
              size: 20,
              color: Color(0xFFFFFFFF),
            ),
            const Spacer(),
            Text(
              station.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: Color(0xFFFFFFFF),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'STATION',
              style: TextStyle(
                fontSize: 10,
                letterSpacing: 0.6,
                fontWeight: FontWeight.w600,
                color: const Color(0xFFFFFFFF).withValues(alpha: 0.75),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
