import 'dart:convert';

import 'package:aria/services/library_store.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/search_history.dart';
import 'package:aria/services/search_router.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:aria/ui/screens/collection_screen.dart';
import 'package:aria/ui/screens/search_screen.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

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

Map<String, dynamic> _row(String id, String title, String artist) => {
  'musicResponsiveListItemRenderer': {
    'playlistItemData': {'videoId': id},
    'flexColumns': [
      {
        'musicResponsiveListItemFlexColumnRenderer': {'text': _runs(title)},
      },
      {
        'musicResponsiveListItemFlexColumnRenderer': {'text': _runs(artist)},
      },
    ],
    'fixedColumns': [
      {
        'musicResponsiveListItemFixedColumnRenderer': {'text': _runs('3:21')},
      },
    ],
  },
};

MockClient _client() => MockClient((req) async {
  if (req.url.path.endsWith('/browse')) {
    return _json({
      'contents': {
        'singleColumnBrowseResultsRenderer': {
          'tabs': [
            {
              'tabRenderer': {
                'content': {
                  'sectionListRenderer': {
                    'contents': [
                      {
                        'musicShelfRenderer': {
                          'title': _runs('Songs'),
                          'contents': [
                            _row('aaaaaaaaaaa', 'Lagu Satu', 'Artis Satu'),
                            _row('bbbbbbbbbbb', 'Lagu Dua', 'Artis Dua'),
                          ],
                        },
                      },
                    ],
                  },
                },
              },
            },
          ],
        },
      },
    });
  }
  return _json({});
});

Widget _harness(YtMusicApi api) => MultiProvider(
  providers: [
    Provider<YtMusicApi>.value(value: api),
    ChangeNotifierProvider<PlayerController>(
      create: (_) => PlayerController(api: api),
    ),
    ChangeNotifierProvider<LibraryStore>(create: (_) => LibraryStore()),
    ChangeNotifierProvider<SearchRouter>(create: (_) => SearchRouter()),
    ChangeNotifierProvider<SearchHistory>(create: (_) => SearchHistory()),
  ],
  child: const CupertinoApp(home: SearchScreen()),
);

void main() {
  // The bug this guards against only fired in portrait: in landscape
  // CupertinoSliverNavigationBar skips its large title, so a missing
  // `largeTitle` went unnoticed by widget tests running at the default
  // 800x600 viewport while every real phone rendered a blank screen.
  void usePhonePortrait(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  testWidgets('tapping a browse category tile opens the genre chart', (
    tester,
  ) async {
    usePhonePortrait(tester);
    final api = YtMusicApi(client: _client());
    await tester.pumpWidget(_harness(api));
    await tester.pumpAndSettle();

    expect(find.text('Browse Categories'), findsOneWidget);
    await tester.tap(find.text('Pop'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Lagu Satu'), findsOneWidget);
  });

  testWidgets('category page shows its title and a song list', (tester) async {
    usePhonePortrait(tester);
    final api = YtMusicApi(client: _client());
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<YtMusicApi>.value(value: api),
          ChangeNotifierProvider<PlayerController>(
            create: (_) => PlayerController(api: api),
          ),
          ChangeNotifierProvider<LibraryStore>(create: (_) => LibraryStore()),
        ],
        child: CupertinoApp(
          home: CollectionScreen(collection: api.genreCard('Pop')!),
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 2));

    expect(tester.takeException(), isNull);
    expect(find.text('Lagu Satu'), findsOneWidget);
    expect(find.text('POPULAR SONGS'), findsOneWidget);
  });

  testWidgets('a genre with no songs shows a retry instead of a blank page', (
    tester,
  ) async {
    usePhonePortrait(tester);
    final api = YtMusicApi(
      client: MockClient(
        (_) async => http.Response(jsonEncode(<String, dynamic>{}), 200),
      ),
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<YtMusicApi>.value(value: api),
          ChangeNotifierProvider<PlayerController>(
            create: (_) => PlayerController(api: api),
          ),
          ChangeNotifierProvider<LibraryStore>(create: (_) => LibraryStore()),
        ],
        child: CupertinoApp(
          home: CollectionScreen(collection: api.genreCard('Pop')!),
        ),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 2));

    expect(tester.takeException(), isNull);
    expect(find.text('Couldn\'t load this chart.'), findsOneWidget);
    expect(find.text('Try Again'), findsOneWidget);
  });
}
