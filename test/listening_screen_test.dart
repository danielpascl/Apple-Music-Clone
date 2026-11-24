import 'package:aria/models/song.dart';
import 'package:aria/services/library_store.dart';
import 'package:aria/services/listen_stats.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:aria/ui/screens/listening_screen.dart';
import 'package:aria/ui/widgets/aria_dialog.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _song(String id, String artist) => Song(
  id: id,
  title: 'Track $id',
  artist: artist,
  album: 'Album $artist',
  imageUrl: 'https://img/$id.jpg',
  duration: const Duration(minutes: 3),
);

/// Feeds [song] in one-second steps, the way the player reports position, so
/// each tick stays inside the gap the store accepts.
void _spend(ListenStats stats, Song song, {int seconds = 40}) {
  var position = Duration.zero;
  stats.recordTick(song, position, playing: true);
  for (var i = 0; i < seconds; i++) {
    position += const Duration(seconds: 1);
    stats.recordTick(song, position, playing: true);
  }
}

PlayerController _player() => PlayerController(
  api: YtMusicApi(client: MockClient((_) async => http.Response('{}', 200))),
);

Widget _harness(ListenStats stats, PlayerController player) => MultiProvider(
  providers: [
    ChangeNotifierProvider<ListenStats>.value(value: stats),
    ChangeNotifierProvider<LibraryStore>(create: (_) => LibraryStore()),
    ChangeNotifierProvider<PlayerController>.value(value: player),
  ],
  child: const CupertinoApp(home: ListeningScreen()),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('an empty history invites a first play', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final stats = ListenStats();
    final player = _player();
    await tester.pumpWidget(_harness(stats, player));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Nothing to recap yet'), findsOneWidget);
    expect(find.text('Top Artists'), findsNothing);
    stats.dispose();
  });

  testWidgets('a history shows counts and top lists', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final stats = ListenStats();
    final player = _player();
    _spend(stats, _song('a', 'Nadia'));
    _spend(stats, _song('b', 'Rune'), seconds: 80);

    await tester.pumpWidget(_harness(stats, player));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Last 7 Days'), findsOneWidget);
    expect(find.text('Top Artists'), findsOneWidget);
    expect(find.text('Top Songs'), findsOneWidget);
    expect(find.text('2 min'), findsOneWidget);
    stats.dispose();
  });

  testWidgets('clearing asks first and then empties the history', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final stats = ListenStats();
    final player = _player();
    _spend(stats, _song('a', 'Nadia'));

    await tester.pumpWidget(_harness(stats, player));
    await tester.pump(const Duration(milliseconds: 200));

    await tester.tap(find.byIcon(CupertinoIcons.trash));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byType(AriaDialog<bool>), findsOneWidget);
    expect(find.text('Clear Listening History?'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(stats.hasHistory, isTrue);

    await tester.tap(find.byIcon(CupertinoIcons.trash));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.text('Clear'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(stats.hasHistory, isFalse);
    expect(find.text('Nothing to recap yet'), findsOneWidget);
    stats.dispose();
  });

  testWidgets('the library row summarises the total', (tester) async {
    final stats = ListenStats();
    _spend(stats, _song('a', 'Nadia'));

    await tester.pumpWidget(
      ChangeNotifierProvider<ListenStats>.value(
        value: stats,
        child: const CupertinoApp(
          home: CupertinoPageScaffold(child: ListeningSummaryRow()),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Listening'), findsOneWidget);
    expect(find.text('Under a minute'), findsOneWidget);
    stats.dispose();
  });
}
