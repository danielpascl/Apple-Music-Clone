import 'dart:convert';

import 'package:aria/services/app_settings.dart';
import 'package:aria/services/lyrics_resolver.dart';
import 'package:aria/services/playback_memory.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/search_router.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:aria/ui/apple_theme.dart';
import 'package:aria/ui/screens/lyrics_screen.dart';
import 'package:aria/models/song.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:provider/provider.dart';

import 'fake_just_audio_platform.dart';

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
/// words for any browse id that looks like one. The `/player` endpoint answers
/// with a playable stream so a `PlayerController` can actually load the track.
MockClient _client({required bool hasLyrics}) => MockClient((req) async {
  if (req.url.path.endsWith('/player')) {
    return _json({
      'streamingData': {
        'formats': [
          {
            'url': 'https://example.test/audio.m4a',
            'mimeType': 'audio/mp4',
            'bitrate': 128000,
            'contentLength': '1000',
          },
        ],
        'adaptiveFormats': [],
      },
    });
  }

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

/// Stands in for lrclib.net. [synced] is served from the search endpoint; a
/// null value makes every lookup miss so the screen has to fall through to the
/// catalogue provider.
MockClient _lrcLib({String? synced}) => MockClient((req) async {
  if (synced == null) return http.Response('not found', 404);
  if (req.url.path == '/api/search') {
    return _json([
      {
        'id': 1,
        'trackName': 'Bertahan Lama',
        'artistName': 'Bernadya',
        'albumName': 'Sialnya, Hidup Harus Tetap Berjalan',
        'duration': 210,
        'instrumental': false,
        'plainLyrics': 'Baris satu\nBaris dua',
        'syncedLyrics': synced,
      },
    ]);
  }
  return http.Response('not found', 404);
});

Widget _harness(YtMusicApi api, {String? synced}) => MultiProvider(
  providers: [
    Provider<YtMusicApi>.value(value: api),
    ChangeNotifierProvider<AppSettings>(create: (_) => AppSettings()),
  ],
  child: CupertinoApp(
    home: LyricsScreen(
      song: _song,
      resolver: LyricsResolver(
        api: api,
        lrcLib: LrcLib(client: _lrcLib(synced: synced)),
      ),
    ),
  ),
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

  testWidgets('timed words from lrclib become the karaoke view', (
    tester,
  ) async {
    final api = YtMusicApi(client: _client(hasLyrics: true));
    await tester.pumpWidget(
      _harness(api, synced: '[00:04.00]Baris satu\n[00:09.50]Baris dua\n'),
    );
    await tester.pumpAndSettle();

    expect(find.text('Baris satu'), findsOneWidget);
    expect(find.text('Baris dua'), findsOneWidget);
    // The provider that supplied the timing is credited, and the timeline nudge
    // is only offered when there is a timeline to nudge.
    expect(find.text('LRCLIB'), findsOneWidget);
    expect(find.text('Timing None'), findsOneWidget);
    expect(find.text('Sumber: LyricFind'), findsNothing);
  });

  testWidgets('the offset control steps and resets the timing', (tester) async {
    final api = YtMusicApi(client: _client(hasLyrics: true));
    await tester.pumpWidget(
      _harness(api, synced: '[00:04.00]Baris satu\n[00:09.50]Baris dua\n'),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(CupertinoIcons.plus_circle));
    await tester.pumpAndSettle();
    expect(find.text('Timing +0.5s'), findsOneWidget);

    await tester.tap(find.byIcon(CupertinoIcons.plus_circle));
    await tester.pumpAndSettle();
    expect(find.text('Timing +1.0s'), findsOneWidget);

    // Tapping the readout is the reset, so a listener who has lost the thread
    // does not have to count steps back.
    await tester.tap(find.text('Timing +1.0s'));
    await tester.pumpAndSettle();
    expect(find.text('Timing None'), findsOneWidget);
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

  testWidgets('the sung line is painted in the brand colour, unswept', (
    tester,
  ) async {
    final platform = FakeJustAudioPlatform();
    JustAudioPlatform.instance = platform;

    late final AudioPlayer audio;
    late final PlayerController player;

    // The player talks to its platform through real async gaps, which the
    // widget tester's fake clock would never drain on its own.
    await tester.runAsync(() async {
      audio = AudioPlayer(androidApplyAudioAttributes: false);
      final api = YtMusicApi(client: _client(hasLyrics: true));
      player = PlayerController(api: api, player: audio);
      player.bind();

      // Five seconds in: the first line has started, the second has not.
      await player.restore(
        PlaybackState(
          queue: const [_song],
          order: const [_song],
          index: 0,
          position: const Duration(seconds: 5),
          shuffle: false,
          repeat: 'off',
        ),
      );
    });
    addTearDown(() async {
      await tester.runAsync(() async {
        player.dispose();
        await audio.dispose();
      });
    });

    expect(player.position, const Duration(seconds: 5));

    final api = YtMusicApi(client: _client(hasLyrics: true));

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<YtMusicApi>.value(value: api),
          ChangeNotifierProvider<AppSettings>(create: (_) => AppSettings()),
          ChangeNotifierProvider<PlayerController>.value(value: player),
        ],
        child: CupertinoApp(
          home: LyricsScreen(
            song: _song,
            resolver: LyricsResolver(
              api: api,
              lrcLib: LrcLib(
                client: _lrcLib(
                  synced: '[00:04.00]Baris satu\n[00:09.50]Baris dua\n',
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // The live player keeps the frame schedule busy, so settle by hand.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // No gradient sweep: the marker is a plain colour on the current line.
    expect(find.byType(ShaderMask), findsNothing);

    final context = tester.element(find.text('Baris satu'));
    final brand = AppleColors.brandOf(context);
    final active = tester.widget<Text>(find.text('Baris satu'));
    final idle = tester.widget<Text>(find.text('Baris dua'));

    expect(active.style!.color, brand);
    expect(active.style!.fontWeight, FontWeight.w800);
    expect(idle.style!.color, isNot(brand));
    // The words are set large enough to read from a pocket-sized phone.
    expect(active.style!.fontSize, greaterThanOrEqualTo(24));
  });
}
