import 'package:aria/models/song.dart';
import 'package:aria/services/download_manager.dart';
import 'package:aria/services/download_store.dart';
import 'package:aria/services/library_store.dart';
import 'package:aria/services/listen_stats.dart';
import 'package:aria/services/local_library.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/search_router.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:aria/ui/screens/collection_screen.dart';
import 'package:aria/ui/screens/library_screen.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _song(String id, {String title = 'Track'}) => Song(
  id: id,
  title: title,
  artist: 'Aria',
  album: 'First Light',
  imageUrl: '',
  duration: const Duration(minutes: 3),
  albumId: LocalLibrary.albumIdFor('Aria', 'First Light'),
);

LocalTrack _track(Song song) =>
    LocalTrack(song: song, path: '/music/${song.id}.mp3', addedAt: 0);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  void usePhonePortrait(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Future<LocalLibrary> seeded() async {
    final library = LocalLibrary();
    await library.load();
    await library.addAll([
      _track(_song('local:1', title: 'One')),
      _track(_song('local:2', title: 'Two')),
    ]);
    return library;
  }

  Widget harness({
    required Widget home,
    required LocalLibrary local,
    required LibraryStore store,
    required YtMusicApi api,
  }) {
    final downloads = DownloadStore();
    return MultiProvider(
      providers: [
        Provider<YtMusicApi>.value(value: api),
        ChangeNotifierProvider<LibraryStore>.value(value: store),
        ChangeNotifierProvider<LocalLibrary>.value(value: local),
        ChangeNotifierProvider<ListenStats>(create: (_) => ListenStats()),
        ChangeNotifierProvider<SearchRouter>(create: (_) => SearchRouter()),
        ChangeNotifierProvider<PlayerController>(
          create: (_) => PlayerController(
            api: api,
            localPath: (song) => local.pathOf(song),
          ),
        ),
        ChangeNotifierProvider<DownloadStore>.value(value: downloads),
        Provider<DownloadManager>.value(
          value: DownloadManager(
            store: downloads,
            resolveUrl: (song, {force = false}) async => null,
          ),
        ),
      ],
      child: CupertinoApp(home: home),
    );
  }

  testWidgets('a local album offers editing but no download actions', (
    tester,
  ) async {
    usePhonePortrait(tester);
    final api = YtMusicApi(
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    final local = await seeded();
    final store = LibraryStore();
    await store.load();

    await tester.pumpWidget(
      harness(
        home: CollectionScreen(collection: local.collections.first),
        local: local,
        store: store,
        api: api,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('First Light'), findsWidgets);
    expect(find.text('Edit'), findsOneWidget);

    await tester.tap(find.byIcon(CupertinoIcons.ellipsis).first);
    await tester.pumpAndSettle();

    // The file already lives on the device, so offline actions are pointless.
    expect(find.text('Download'), findsNothing);
    expect(find.text('Remove Download'), findsNothing);
    expect(find.text('Remove from Aria'), findsOneWidget);
    expect(find.text('Play Next'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('removing a track keeps the file and drops the row', (
    tester,
  ) async {
    usePhonePortrait(tester);
    final api = YtMusicApi(
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    final local = await seeded();
    final store = LibraryStore();
    await store.load();

    await tester.pumpWidget(
      harness(
        home: CollectionScreen(collection: local.collections.first),
        local: local,
        store: store,
        api: api,
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(CupertinoIcons.ellipsis).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove from Aria'));
    await tester.pumpAndSettle();

    expect(local.count, 1);
    expect(local.pathOfId('local:1'), isNull);
    expect(find.text('One'), findsNothing);
    expect(find.text('Two'), findsOneWidget);
  });

  testWidgets('the Library shelf lists imported albums', (tester) async {
    usePhonePortrait(tester);
    final api = YtMusicApi(
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    final local = await seeded();
    final store = LibraryStore();
    await store.load();

    await tester.pumpWidget(
      harness(
        home: const LibraryScreen(),
        local: local,
        store: store,
        api: api,
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('On this Device'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.text('On this Device'), findsOneWidget);
    expect(find.text('Local Files'), findsOneWidget);
    expect(find.text('First Light'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
