import 'dart:convert';

import 'package:aria/models/artist.dart';
import 'package:aria/services/library_store.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:aria/ui/screens/artist_screen.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _artist = Artist(id: 'UCUn9Xjvg8fwqpa58-_XO6zw', name: 'Bernadya');

Map<String, dynamic> _text(String value) => {
  'runs': [
    {'text': value},
  ],
};

Widget _harness(YtMusicApi api) => MultiProvider(
  providers: [
    Provider<YtMusicApi>.value(value: api),
    ChangeNotifierProvider<PlayerController>(
      create: (_) => PlayerController(api: api),
    ),
    ChangeNotifierProvider<LibraryStore>(create: (_) => LibraryStore()),
  ],
  child: const CupertinoApp(home: ArtistScreen(artist: _artist)),
);

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json'},
);

/// A header-only page, the shape a label or auto-generated Topic channel
/// returns: an avatar and a name, but no albums, singles, bio or songs.
Map<String, dynamic> _headerOnlyPage(String title) => {
  'header': {
    'musicImmersiveHeaderRenderer': {
      'title': _text(title),
      'thumbnail': {
        'musicThumbnailRenderer': {
          'thumbnail': {
            'thumbnails': [
              {'url': 'https://example.com/avatar.jpg'},
            ],
          },
        },
      },
    },
  },
};

Map<String, dynamic> _fullPage() => {
  'header': {
    'musicImmersiveHeaderRenderer': {
      'title': _text('Bernadya'),
      'description': _text('Penyanyi asal Surabaya.'),
      'thumbnail': {
        'musicThumbnailRenderer': {
          'thumbnail': {
            'thumbnails': [
              {'url': 'https://example.com/avatar.jpg'},
            ],
          },
        },
      },
    },
  },
  'shelves': [
    {
      'musicCarouselShelfRenderer': {
        'header': {
          'musicCarouselShelfBasicHeaderRenderer': {'title': _text('Album')},
        },
        'contents': [
          {
            'musicTwoRowItemRenderer': {
              'title': _text('Sialnya, Hidup Harus Tetap Berjalan'),
              'navigationEndpoint': {
                'browseEndpoint': {'browseId': 'MPREb_album1'},
              },
            },
          },
        ],
      },
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  // Artist pages used to render blank on every phone: the nav bar had no
  // `largeTitle`, which only asserts in portrait. The default 800x600 test
  // viewport is landscape and hid the bug entirely.
  void usePhonePortrait(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  testWidgets('shows a retry message instead of a blank page', (tester) async {
    usePhonePortrait(tester);
    // Label channels pass the header check in getArtist but carry no content,
    // which used to leave a bare avatar over empty space.
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/browse')) {
        return _json(_headerOnlyPage('BAJOL NDANU MANAGEMENT'));
      }
      return _json({'contents': []});
    });

    await tester.pumpWidget(
      _harness(YtMusicApi(client: client, country: 'ID', language: 'id')),
    );
    await tester.pumpAndSettle(const Duration(seconds: 2));

    expect(tester.takeException(), isNull);
    expect(find.text('Couldn\'t load this artist.'), findsOneWidget);
    expect(find.text('Try Again'), findsOneWidget);
  });

  testWidgets('renders bio, top songs and albums when the page has content', (
    tester,
  ) async {
    usePhonePortrait(tester);
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/browse')) {
        return _json(_fullPage());
      }
      return _json({
        'contents': [
          {
            'musicResponsiveListItemRenderer': {
              'playlistItemData': {'videoId': 'song0000001'},
              'flexColumns': [
                {
                  'musicResponsiveListItemFlexColumnRenderer': {
                    'text': _text('Untungnya, Hidup Harus Tetap Berjalan'),
                  },
                },
                {
                  'musicResponsiveListItemFlexColumnRenderer': {
                    'text': _text('Bernadya • Album • 3.33'),
                  },
                },
              ],
            },
          },
        ],
      });
    });

    await tester.pumpWidget(
      _harness(YtMusicApi(client: client, country: 'ID', language: 'id')),
    );
    await tester.pumpAndSettle(const Duration(seconds: 2));

    expect(tester.takeException(), isNull);
    expect(find.text('Penyanyi asal Surabaya.'), findsOneWidget);
    expect(find.text('Top Songs'), findsOneWidget);
    expect(find.text('Albums'), findsOneWidget);
    expect(find.text('Sialnya, Hidup Harus Tetap Berjalan'), findsOneWidget);
  });
}
