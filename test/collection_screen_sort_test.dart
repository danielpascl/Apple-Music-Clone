import 'package:aria/models/collection.dart';
import 'package:aria/models/song.dart';
import 'package:aria/services/library_store.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:aria/ui/screens/collection_screen.dart';
import 'package:aria/ui/widgets/wordmark.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _song(String id, {String? title}) => Song(
  id: id,
  title: title ?? id,
  artist: 'Artist',
  album: 'Album',
  imageUrl: '',
  duration: const Duration(seconds: 100),
);

const _songs = [
  Song(
    id: 'a',
    title: 'Cherry',
    artist: 'Zed',
    album: 'Blue',
    imageUrl: '',
    duration: Duration(seconds: 300),
  ),
  Song(
    id: 'b',
    title: 'Apple',
    artist: 'Mia',
    album: 'Red',
    imageUrl: '',
    duration: Duration(seconds: 100),
  ),
];

Collection _album({String id = 'user:mix', List<Song> songs = _songs}) =>
    Collection(
      id: id,
      title: 'Mix',
      subtitle: 'My Album',
      imageUrl: '',
      kind: CollectionKind.album,
      songs: songs,
      songCount: songs.length,
    );

/// A page that came from the catalogue rather than the library, so it carries
/// the extra description and the source attribution.
Collection _remotePlaylist() => Collection(
  id: 'VLPLpreview',
  title: 'Late Night Drive',
  subtitle: 'Aria',
  imageUrl: '',
  kind: CollectionKind.playlist,
  songs: _songs,
  songCount: 2,
  about: 'Slow synths for the empty motorway home.',
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<LibraryStore> harness(WidgetTester tester, Collection album) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final store = LibraryStore();
    await store.load();
    final local = album.id.startsWith('user:');
    if (local) {
      await store.createAlbum(album.title, first: album.songs.first);
      for (final song in album.songs.skip(1)) {
        await store.addToAlbum(store.albums.first.id, song);
      }
    }
    final shown = local ? store.albums.first : album;
    final api = YtMusicApi(
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    final player = PlayerController(api: api);
    addTearDown(player.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<YtMusicApi>.value(value: api),
          ChangeNotifierProvider<LibraryStore>.value(value: store),
          ChangeNotifierProvider<PlayerController>.value(value: player),
        ],
        child: CupertinoApp(home: CollectionScreen(collection: shown)),
      ),
    );
    await tester.pumpAndSettle();
    return store;
  }

  testWidgets('a user album offers Edit and the sort button', (tester) async {
    await harness(tester, _album());

    expect(find.text('Edit'), findsOneWidget);
    expect(find.byIcon(CupertinoIcons.arrow_up_arrow_down), findsOneWidget);
    expect(find.text('Edit'.toUpperCase()), findsNothing);
  });

  testWidgets('Edit drops in drag handles and Done puts them away', (
    tester,
  ) async {
    await harness(tester, _album());

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();

    expect(find.byIcon(CupertinoIcons.line_horizontal_3), findsNWidgets(2));
    expect(find.text('DRAG TO REORDER'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(find.byIcon(CupertinoIcons.line_horizontal_3), findsNothing);
    expect(find.text('Edit'), findsOneWidget);
  });

  testWidgets('dragging a track down saves the new order', (tester) async {
    final store = await harness(tester, _album());
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();

    // Long-press the first grip, then drag past the second row.
    final grip = find.byIcon(CupertinoIcons.line_horizontal_3).first;
    final gesture = await tester.startGesture(tester.getCenter(grip));
    await tester.pump(const Duration(milliseconds: 700));
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, 14));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(store.albums.first.songs.map((s) => s.id).toList(), ['b', 'a']);
  });

  testWidgets('sorting by title reorders the visible list only', (
    tester,
  ) async {
    final store = await harness(tester, _album());
    expect(find.text('Cherry'), findsOneWidget);

    await tester.tap(find.byIcon(CupertinoIcons.arrow_up_arrow_down));
    await tester.pumpAndSettle();

    expect(find.text('Sort & Filter'), findsOneWidget);
    await tester.tap(find.text('Title'));
    await tester.pumpAndSettle();

    // Descending flips the pill, then Done applies it.
    await tester.tap(find.text('Descending'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    final titles = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data)
        .whereType<String>()
        .where((t) => t == 'Cherry' || t == 'Apple')
        .toList();
    expect(titles, ['Cherry', 'Apple']);
    // The saved order is untouched.
    expect(store.albums.first.songs.map((s) => s.id), ['a', 'b']);
  });

  testWidgets('filtering to nothing shows a clear-filter state', (
    tester,
  ) async {
    await harness(tester, _album());

    await tester.tap(find.byIcon(CupertinoIcons.arrow_up_arrow_down));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(CupertinoSearchTextField), 'zzzz');
    await tester.pumpAndSettle();

    expect(find.text('0 of 2 songs match'), findsOneWidget);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(find.text('Nothing matches “zzzz”'), findsOneWidget);

    await tester.tap(find.text('Clear Filter'));
    await tester.pumpAndSettle();

    expect(find.text('Cherry'), findsOneWidget);
  });

  testWidgets('a single-song album hides both controls', (tester) async {
    await harness(tester, _album(songs: [_song('solo', title: 'Solo')]));

    expect(find.text('Edit'), findsNothing);
    expect(find.byIcon(CupertinoIcons.arrow_up_arrow_down), findsNothing);
  });

  testWidgets('an imported playlist cannot be rearranged', (tester) async {
    await harness(
      tester,
      Collection(
        id: 'import:spotify:abc',
        title: 'Imported',
        subtitle: 'Spotify',
        imageUrl: '',
        kind: CollectionKind.playlist,
        songs: _songs,
        songCount: 2,
      ),
    );

    expect(find.text('Edit'), findsNothing);
    // Sorting still makes sense for a list Aria did not order itself.
    expect(find.byIcon(CupertinoIcons.arrow_up_arrow_down), findsOneWidget);

    await tester.tap(find.byIcon(CupertinoIcons.arrow_up_arrow_down));
    await tester.pumpAndSettle();

    // No "Custom" pill: the saved order is not something the user owns.
    expect(find.text('Custom'), findsNothing);
    expect(find.text('Title'), findsOneWidget);
  });

  testWidgets('the header previews what is inside before it plays', (
    tester,
  ) async {
    await harness(tester, _remotePlaylist());

    expect(find.text('Late Night Drive'), findsWidgets);
    // Kind and running time, so the size of the list is known up front.
    expect(find.text('Playlist · 6 min'), findsOneWidget);
    expect(find.text('Playlist'), findsOneWidget);
    expect(
      find.text('Slow synths for the empty motorway home.'),
      findsOneWidget,
    );
    // Aria signs the page it serves.
    expect(find.byType(Wordmark), findsOneWidget);
  });

  testWidgets('a page without a description still names its kind', (
    tester,
  ) async {
    await harness(tester, _album());

    expect(find.text('Album · 6 min'), findsOneWidget);
    expect(find.byType(Wordmark), findsOneWidget);
  });

  testWidgets('only a playlist offers Add Songs', (tester) async {
    await harness(tester, _remotePlaylist());
    expect(find.text('Add Songs'), findsOneWidget);

    await harness(tester, _album());
    expect(find.text('Add Songs'), findsNothing);
  });

  testWidgets('songs added to a playlist show up in its list', (tester) async {
    final store = await harness(tester, _remotePlaylist());
    await store.addToPlaylist('VLPLpreview', _song('c', title: 'Kiwi'));
    await tester.pumpAndSettle();

    expect(find.text('Kiwi'), findsOneWidget);
    expect(find.text('3 songs'), findsOneWidget);
  });

  testWidgets('an added song can be removed again from its row menu', (
    tester,
  ) async {
    final store = await harness(tester, _remotePlaylist());
    await store.addToPlaylist('VLPLpreview', _song('c', title: 'Kiwi'));
    await tester.pumpAndSettle();

    // The source's own songs are not removable; only the added one is.
    await tester.tap(find.byIcon(CupertinoIcons.ellipsis).first);
    await tester.pumpAndSettle();
    expect(find.text('Remove from Playlist'), findsOneWidget);
    await tester.tap(find.text('Remove from Playlist'));
    await tester.pumpAndSettle();

    expect(store.extraSongsFor('VLPLpreview'), isEmpty);
    expect(find.text('Kiwi'), findsNothing);
  });

  testWidgets('tapping Add Songs opens the picker', (tester) async {
    await harness(tester, _remotePlaylist());

    await tester.tap(find.text('Add Songs'));
    // The sheet spins while it looks up suggestions, so settle by hand.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(CupertinoSearchTextField), findsWidgets);
    expect(find.text('Done'), findsOneWidget);
  });
}
