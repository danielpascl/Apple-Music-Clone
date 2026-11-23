import 'dart:convert';

import 'package:aria/services/app_settings.dart';
import 'package:aria/services/search_router.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:aria/ui/screens/lyrics_screen.dart';
import 'package:aria/models/song.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

const _song = Song(
  id: 'song0000001',
  title: 'Bertahan Lama',
  artist: 'Bernadya',
  album: 'Sialnya, Hidup Harus Tetap Berjalan',
  imageUrl: '',
  duration: Duration(seconds: 210),
);

Map<String, dynamic> _runs(String value) => {
  'runs': [
    {'text': value},
  ],
};

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json'},
);

/// Answers `next` with a lyrics tab when [hasLyrics] is set, then serves the
/// words for any browse id that looks like one.
MockClient _client({required bool hasLyrics}) => MockClient((req) async {
  if (req.url.path.endsWith('/next')) {
    return _json({
      'contents': [
        if (hasLyrics)
          {
            'tabRenderer': {
              'title': _runs('Lirik'),
              'endpoint': {
                'browseEndpoint': {
                  'browseId': 'MPLYt_song0000001',
                  'browseEndpointContextSupportedConfigs': {
                    'browseEndpointContextMusicConfig': {
                      'pageType': 'MUSIC_PAGE_TYPE_TRACK_LYRICS',
                    },
                  },
                },
              },
            },
          },
      ],
    });
  }

  return _json({
    'contents': {
      'sectionListRenderer': {
        'contents': [
          {
            'musicDescriptionShelfRenderer': {
              'description': {
                'runs': [
                  {'text': 'Bait pertama\n'},
                  {'text': 'Bait kedua'},
                ],
              },
              'footer': _runs('Sumber: LyricFind'),
            },
          },
        ],
      },
    },
  });
});

Widget _harness(YtMusicApi api) => MultiProvider(
  providers: [
    Provider<YtMusicApi>.value(value: api),
    ChangeNotifierProvider<AppSettings>(create: (_) => AppSettings()),
  ],
  child: const CupertinoApp(home: LyricsScreen(song: _song)),
);

void main() {
  test('a search request ignores blanks and re-fires repeated names', () {
    final router = SearchRouter();
    var notified = 0;
    router.addListener(() => notified++);

    router.searchFor('   ');
    expect(router.query, isNull);
    expect(notified, 0);

    router.searchFor('Bernadya');
    final first = router.requestId;
    // Tapping the same artist again from another screen must run again, which
    // only works because the id is bumped rather than the text compared.
    router.searchFor('Bernadya');

    expect(router.query, 'Bernadya');
    expect(router.requestId, greaterThan(first));
    expect(notified, 2);
  });

  testWidgets('lyrics render line by line with their attribution', (
    tester,
  ) async {
    final api = YtMusicApi(client: _client(hasLyrics: true));
    await tester.pumpWidget(_harness(api));
    await tester.pumpAndSettle();

    expect(find.text('Bertahan Lama'), findsOneWidget);
    expect(find.text('Bait pertama'), findsOneWidget);
    expect(find.text('Bait kedua'), findsOneWidget);
    expect(find.text('Sumber: LyricFind'), findsOneWidget);
  });

  testWidgets('a song without words explains itself instead of spinning', (
    tester,
  ) async {
    final api = YtMusicApi(client: _client(hasLyrics: false));
    await tester.pumpWidget(_harness(api));
    await tester.pumpAndSettle();

    expect(find.text('No lyrics'), findsOneWidget);
    expect(find.byType(CupertinoActivityIndicator), findsNothing);
  });
}
