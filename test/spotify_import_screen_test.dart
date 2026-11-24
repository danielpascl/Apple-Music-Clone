import 'dart:convert';

import 'package:aria/models/collection.dart';
import 'package:aria/models/song.dart';
import 'package:aria/services/library_store.dart';
import 'package:aria/services/listen_stats.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/search_router.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:aria/ui/screens/collection_screen.dart';
import 'package:aria/ui/screens/library_screen.dart';
import 'package:aria/ui/screens/spotify_import_screen.dart';
import 'package:aria/ui/widgets/aria_dialog.dart';
import 'package:aria/ui/widgets/track_row.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _playlistId = '37i9dQZF1DXcBWIGoYBM5M';

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json'},
);

Map<String, dynamic> _runs(String value) => {
  'runs': [
    {'text': value},
  ],
};

Map<String, dynamic> _row(String id, String title, String byline) => {
  'musicResponsiveListItemRenderer': {
    'playlistItemData': {'videoId': id},
    'flexColumns': [
      {
        'musicResponsiveListItemFlexColumnRenderer': {'text': _runs(title)},
      },
      {
        'musicResponsiveListItemFlexColumnRenderer': {'text': _runs(byline)},
      },
    ],
    'fixedColumns': [
      {
        'musicResponsiveListItemFixedColumnRenderer': {'text': _runs('4:04')},
      },
    ],
  },
};

String _embedHtml() =>
    '<html><body><script id="__NEXT_DATA__" '
    'type="application/json">'
    '${jsonEncode({
      'props': {
        'pageProps': {
          'state': {
            'data': {
              'entity': {
                'type': 'playlist',
                'id': _playlistId,
                'name': 'Today\'s Top Hits',
                'subtitle': 'Spotify',
                'coverArt': {
                  'sources': [
                    {'url': 'https://i.scdn.co/image/abc'},
                  ],
                },
                'trackList': [
                  {'title': 'Getting Older', 'subtitle': 'Billie Eilish', 'duration': 244221},
                ],
              },
            },
          },
        },
      },
    })}'
    '</script></body></html>';

/// Answers the Spotify embed page and the YouTube Music search it leads to.
MockClient _importClient() => MockClient((req) async {
  if (req.url.host == 'open.spotify.com') {
    return http.Response(_embedHtml(), 200);
  }
  return _json({
    'contents': {
      'musicShelfRenderer': {
        'contents': [
          _row(
            'aaaaaaaaaaa',
            'Getting Older',
            'Billie Eilish • Happier Than Ever',
          ),
        ],
      },
    },
  });
});

Widget _harness({
  required YtMusicApi api,
  required LibraryStore library,
  required Widget home,
}) => MultiProvider(
  providers: [
    Provider<YtMusicApi>.value(value: api),
    ChangeNotifierProvider<PlayerController>(
      create: (_) => PlayerController(api: api),
    ),
    ChangeNotifierProvider<LibraryStore>.value(value: library),
    ChangeNotifierProvider<ListenStats>(create: (_) => ListenStats()),
    ChangeNotifierProvider<SearchRouter>(create: (_) => SearchRouter()),
  ],
  child: CupertinoApp(home: home),
);

/// The progress screen spins a [CupertinoActivityIndicator] forever, so
/// `pumpAndSettle` would never return.
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  int steps = 80,
}) async {
  for (var i = 0; i < steps && !done(); i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  // Widget tests default to a landscape 800x600 viewport, where
  // CupertinoSliverNavigationBar silently drops its large title.
  void usePhonePortrait(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the Imported shelf offers an import when it is empty', (
    tester,
  ) async {
    usePhonePortrait(tester);
    final api = YtMusicApi(client: _importClient());
    final library = LibraryStore();
    await library.load();

    await tester.pumpWidget(
      _harness(api: api, library: library, home: const LibraryScreen()),
    );
    await tester.pump(const Duration(milliseconds: 100));

    await _scrollTo(tester, find.text('Imported'));

    expect(find.text('Imported'), findsOneWidget);
    expect(
      find.textContaining('Bring a public Spotify playlist'),
      findsOneWidget,
    );

    await tester.tap(find.byIcon(CupertinoIcons.cloud_download));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.takeException(), isNull);
    expect(find.text('Import from Spotify'), findsOneWidget);
  });

  testWidgets('the Imported shelf lists a stored playlist', (tester) async {
    usePhonePortrait(tester);
    SharedPreferences.setMockInitialValues({
      'aria.imports': jsonEncode([
        Collection(
          id: 'import:$_playlistId',
          title: 'Today\'s Top Hits',
          subtitle: 'Imported from Spotify',
          kind: CollectionKind.playlist,
          songCount: 1,
          songs: const [
            Song(
              id: 'aaaaaaaaaaa',
              title: 'Getting Older',
              artist: 'Billie Eilish',
              album: 'Happier Than Ever',
              imageUrl: '',
              duration: Duration(seconds: 244),
            ),
          ],
        ).toJson(),
      ]),
    });
    final api = YtMusicApi(client: _importClient());
    final library = LibraryStore();
    await library.load();
    expect(library.imports, hasLength(1));

    await tester.pumpWidget(
      _harness(api: api, library: library, home: const LibraryScreen()),
    );
    await tester.pump(const Duration(milliseconds: 100));

    await _scrollTo(tester, find.text('Today\'s Top Hits'));

    expect(find.text('Today\'s Top Hits'), findsOneWidget);
    expect(find.text('1 songs'), findsOneWidget);
  });

  testWidgets('importing a playlist saves it and pops with the collection', (
    tester,
  ) async {
    usePhonePortrait(tester);
    final client = _importClient();
    final api = YtMusicApi(client: client);
    final library = LibraryStore();
    await library.load();

    Collection? imported;
    await tester.pumpWidget(
      _harness(
        api: api,
        library: library,
        home: Builder(
          builder: (context) => CupertinoPageScaffold(
            child: Center(
              child: CupertinoButton(
                onPressed: () async {
                  imported = await Navigator.of(context).push<Collection>(
                    CupertinoPageRoute<Collection>(
                      fullscreenDialog: true,
                      builder: (_) => SpotifyImportScreen(
                        playlistId: _playlistId,
                        client: client,
                      ),
                    ),
                  );
                },
                child: const Text('Start'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Start'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await _pumpUntil(tester, () => imported != null);

    expect(tester.takeException(), isNull);
    expect(imported, isNotNull);
    expect(imported!.id, 'import:$_playlistId');
    expect(imported!.title, 'Today\'s Top Hits');
    expect(imported!.songs, hasLength(1));
    expect(imported!.songs.first.title, 'Getting Older');

    expect(library.imports, hasLength(1));
    expect(library.importById('import:$_playlistId'), isNotNull);
  });

  testWidgets('the import header prints its subtitle only once', (
    tester,
  ) async {
    usePhonePortrait(tester);
    SharedPreferences.setMockInitialValues({
      'aria.imports': jsonEncode([
        Collection(
          id: 'import:$_playlistId',
          title: 'Today\'s Top Hits',
          subtitle: 'Imported from Spotify',
          kind: CollectionKind.playlist,
          songCount: 1,
          songs: const [
            Song(
              id: 'aaaaaaaaaaa',
              title: 'Getting Older',
              artist: 'Billie Eilish',
              album: 'Happier Than Ever',
              imageUrl: '',
              duration: Duration(seconds: 244),
            ),
          ],
        ).toJson(),
      ]),
    });
    final api = YtMusicApi(client: _importClient());
    final library = LibraryStore();
    await library.load();

    await tester.pumpWidget(
      _harness(
        api: api,
        library: library,
        home: CollectionScreen(collection: library.imports.single),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    expect(find.text('Imported from Spotify'), findsOneWidget);
    expect(find.text('1 songs'), findsOneWidget);

    // The song list must start right under the section label, with no band of
    // dead space in between.
    final label = tester.getRect(find.text('PLAYLIST', skipOffstage: false));
    final firstRow = tester.getRect(find.byType(TrackRow).first);
    expect(firstRow.top - label.bottom, lessThan(12));
  });

  testWidgets('removing an import asks before deleting it', (tester) async {
    usePhonePortrait(tester);
    SharedPreferences.setMockInitialValues({
      'aria.imports': jsonEncode([
        Collection(
          id: 'import:$_playlistId',
          title: 'Today\'s Top Hits',
          subtitle: 'Imported from Spotify',
          kind: CollectionKind.playlist,
          songCount: 1,
          songs: const [
            Song(
              id: 'aaaaaaaaaaa',
              title: 'Getting Older',
              artist: 'Billie Eilish',
              album: 'Happier Than Ever',
              imageUrl: '',
              duration: Duration(seconds: 244),
            ),
          ],
        ).toJson(),
      ]),
    });
    final api = YtMusicApi(client: _importClient());
    final library = LibraryStore();
    await library.load();

    await tester.pumpWidget(
      _harness(api: api, library: library, home: const LibraryScreen()),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await _scrollTo(tester, find.text('Today\'s Top Hits'));

    await tester.tap(find.byIcon(CupertinoIcons.ellipsis));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('Remove from Library'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Remove Import?'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(AriaDialog<bool>),
        matching: find.text('Cancel'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(library.imports, hasLength(1));
  });

  testWidgets('confirming removes the import from the library', (tester) async {
    usePhonePortrait(tester);
    SharedPreferences.setMockInitialValues({
      'aria.imports': jsonEncode([
        Collection(
          id: 'import:$_playlistId',
          title: 'Today\'s Top Hits',
          subtitle: 'Imported from Spotify',
          kind: CollectionKind.playlist,
          songCount: 1,
          songs: const [
            Song(
              id: 'aaaaaaaaaaa',
              title: 'Getting Older',
              artist: 'Billie Eilish',
              album: 'Happier Than Ever',
              imageUrl: '',
              duration: Duration(seconds: 244),
            ),
          ],
        ).toJson(),
      ]),
    });
    final api = YtMusicApi(client: _importClient());
    final library = LibraryStore();
    await library.load();

    await tester.pumpWidget(
      _harness(api: api, library: library, home: const LibraryScreen()),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await _scrollTo(tester, find.text('Today\'s Top Hits'));

    await tester.tap(find.byIcon(CupertinoIcons.ellipsis));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('Remove from Library'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('Remove'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.takeException(), isNull);
    expect(library.imports, isEmpty);
  });

  testWidgets('a private playlist shows a retry instead of a blank screen', (
    tester,
  ) async {
    usePhonePortrait(tester);
    final client = MockClient(
      (_) async => http.Response(
        '<html><body><script id="__NEXT_DATA__" type="application/json">'
        '${jsonEncode({
          'props': {
            'pageProps': {'status': 404, 'title': 'Page not found'},
          },
        })}'
        '</script></body></html>',
        200,
      ),
    );
    final api = YtMusicApi(client: client);
    final library = LibraryStore();
    await library.load();

    await tester.pumpWidget(
      _harness(
        api: api,
        library: library,
        home: SpotifyImportScreen(playlistId: _playlistId, client: client),
      ),
    );

    await _pumpUntil(
      tester,
      () => find.text('Import failed').evaluate().isNotEmpty,
    );

    expect(tester.takeException(), isNull);
    expect(find.text('Import failed'), findsOneWidget);
    expect(find.textContaining('private or deleted'), findsOneWidget);
    expect(find.text('Try Again'), findsOneWidget);
    expect(library.imports, isEmpty);
  });
}
