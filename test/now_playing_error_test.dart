import 'package:aria/models/song.dart';
import 'package:aria/services/app_settings.dart';
import 'package:aria/services/library_store.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:aria/ui/screens/now_playing.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _song = Song(
  id: 'abc',
  title: 'Tum Hi Ho',
  artist: 'Arijit Singh',
  album: 'Aashiqui 2',
  imageUrl: '',
  duration: Duration(seconds: 261),
);

Widget _harness(PlayerController player) => MultiProvider(
  providers: [
    ChangeNotifierProvider<PlayerController>.value(value: player),
    ChangeNotifierProvider<LibraryStore>(create: (_) => LibraryStore()),
    ChangeNotifierProvider<AppSettings>(create: (_) => AppSettings()),
  ],
  child: const CupertinoApp(home: NowPlayingScreen()),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late PlayerController player;

  tearDown(() => player.dispose());

  testWidgets('a failed load tells the listener instead of sitting there', (
    tester,
  ) async {
    // An empty stream response resolves to no URL, which is the same path a
    // geo-blocked or dead video takes.
    player = PlayerController(
      api: YtMusicApi(
        client: MockClient((_) async => http.Response('{}', 200)),
      ),
    );

    await tester.pumpWidget(_harness(player));
    await player.playSong(_song);
    await tester.pumpAndSettle();

    expect(player.error, isNotNull);
    expect(find.text(player.error!), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('Retry keeps the queue the tap built', (tester) async {
    var playerCalls = 0;
    player = PlayerController(
      api: YtMusicApi(
        client: MockClient((req) async {
          if (req.url.path.endsWith('/player')) playerCalls++;
          return http.Response('{}', 200);
        }),
      ),
    );

    const queue = [
      _song,
      Song(
        id: 'next',
        title: 'Next',
        artist: 'Arijit Singh',
        album: 'Aashiqui 2',
        imageUrl: '',
        duration: Duration(seconds: 200),
      ),
    ];

    await tester.pumpWidget(_harness(player));
    await player.playSong(_song, queue: queue);
    await tester.pumpAndSettle();

    final before = playerCalls;
    expect(before, greaterThan(0));

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(
      playerCalls,
      greaterThan(before),
      reason: 'Retry must actually re-resolve the stream',
    );
    expect(
      player.queue.map((s) => s.id),
      ['abc', 'next'],
      reason: 'retrying one track must not throw away the rest of the mix',
    );
  });
}
