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

Map<String, dynamic> _thumb(String url) => {
  'musicThumbnailRenderer': {
    'thumbnail': {
      'thumbnails': [
        {'url': url},
      ],
    },
  },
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
      'thumbnail': _thumb('https://example.com/avatar.jpg'),
    },
  },
};

/// Wraps section renderers the way a real artist page does. Titles stay in
/// Indonesian on purpose: the screen must not depend on English shelf names.
Map<String, dynamic> _page(List<Map<String, dynamic>> sections) => {
  'header': {
    'musicImmersiveHeaderRenderer': {
      'title': _text('Bernadya'),
      'description': _text('Penyanyi asal Surabaya.'),
      'monthlyListenerCount': _text('416 jt audiens bulanan'),
      'subscriptionButton': {
        'subscribeButtonRenderer': {
          'longSubscriberCountText': _text('63,5 jt subscriber'),
        },
      },
      'thumbnail': _thumb('https://example.com/banner.jpg'),
      'startRadioButton': {
        'buttonRenderer': {
          'navigationEndpoint': {
            'watchPlaylistEndpoint': {
              'playlistId': 'RDEMb1vAi4rwXXeDlr7NZ68C_w',
            },
          },
        },
      },
    },
  },
  'contents': {
    'singleColumnBrowseResultsRenderer': {
      'tabs': [
        {
          'tabRenderer': {
            'content': {
              'sectionListRenderer': {'contents': sections},
            },
          },
        },
      ],
    },
  },
};

Map<String, dynamic> _songRow(String id, String title, String meta) => {
  'musicResponsiveListItemRenderer': {
    'playlistItemData': {'videoId': id},
    'thumbnail': _thumb('https://example.com/$id.jpg'),
    'flexColumns': [
      {
        'musicResponsiveListItemFlexColumnRenderer': {'text': _text(title)},
      },
      {
        'musicResponsiveListItemFlexColumnRenderer': {'text': _text(meta)},
      },
    ],
  },
};

Map<String, dynamic> _topSongsShelf() => {
  'musicShelfRenderer': {
    'title': _text('Lagu teratas'),
    'contents': [
      _songRow('song0000001', 'Untungnya, Hidup Harus Tetap Berjalan', '3.33'),
    ],
  },
};

Map<String, dynamic> _albumCarousel() => {
  'musicCarouselShelfRenderer': {
    'header': {
      'musicCarouselShelfBasicHeaderRenderer': {'title': _text('Album')},
    },
    'contents': [
      {
        'musicTwoRowItemRenderer': {
          'title': _text('Sialnya, Hidup Harus Tetap Berjalan'),
          'subtitle': _text('Album • 2026'),
          'thumbnailRenderer': _thumb('https://example.com/album1.jpg'),
          'navigationEndpoint': {
            'browseEndpoint': {'browseId': 'MPREb_album1'},
          },
        },
      },
    ],
  },
};

Map<String, dynamic> _videoCarousel() => {
  'musicCarouselShelfRenderer': {
    'header': {
      'musicCarouselShelfBasicHeaderRenderer': {'title': _text('Video')},
    },
    'contents': [
      {
        'musicTwoRowItemRenderer': {
          'title': _text('Bernadya - Live di Surabaya'),
          'subtitle': _text('Bernadya • 5,6 jt x ditonton'),
          'thumbnailRenderer': _thumb('https://example.com/video1.jpg'),
          'navigationEndpoint': {
            'watchEndpoint': {'videoId': 'video000001'},
          },
        },
      },
    ],
  },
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

  testWidgets('renders bio, counts, top songs and albums', (tester) async {
    usePhonePortrait(tester);
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/browse')) {
        return _json(_page([_topSongsShelf(), _albumCarousel()]));
      }
      return _json({'contents': []});
    });

    await tester.pumpWidget(
      _harness(YtMusicApi(client: client, country: 'ID', language: 'id')),
    );
    await tester.pumpAndSettle(const Duration(seconds: 2));

    expect(tester.takeException(), isNull);
    expect(find.text('Penyanyi asal Surabaya.'), findsOneWidget);
    expect(
      find.text('63,5 jt subscriber · 416 jt audiens bulanan'),
      findsOneWidget,
    );
    // Shelf titles come straight from the payload, so the Indonesian ones the
    // API returns are what the user sees.
    expect(find.text('Lagu teratas'), findsOneWidget);
    expect(find.text('Untungnya, Hidup Harus Tetap Berjalan'), findsWidgets);
    expect(find.text('Album'), findsOneWidget);
    expect(find.text('Sialnya, Hidup Harus Tetap Berjalan'), findsOneWidget);
  });

  testWidgets('renders a video shelf from the same section list', (
    tester,
  ) async {
    usePhonePortrait(tester);
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/browse')) {
        return _json(_page([_videoCarousel()]));
      }
      return _json({'contents': []});
    });

    await tester.pumpWidget(
      _harness(YtMusicApi(client: client, country: 'ID', language: 'id')),
    );
    await tester.pumpAndSettle(const Duration(seconds: 2));

    expect(tester.takeException(), isNull);
    expect(find.text('Video'), findsOneWidget);
    expect(find.text('Bernadya - Live di Surabaya'), findsOneWidget);
  });
}
