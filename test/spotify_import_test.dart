import 'dart:convert';

import 'package:aria/services/spotify_import.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> _runs(String value) => {
  'runs': [
    {'text': value},
  ],
};

Map<String, dynamic> _row({
  required String id,
  required String title,
  required String artist,
  String length = '3:30',
}) => {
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
        'musicResponsiveListItemFixedColumnRenderer': {'text': _runs(length)},
      },
    ],
  },
};

Map<String, dynamic> _embed({
  required String name,
  String? owner,
  String cover = 'https://i.scdn.co/image/abc',
  List<Map<String, dynamic>> tracks = const [],
}) => {
  'props': {
    'pageProps': {
      'state': {
        'data': {
          'entity': {
            'type': 'playlist',
            'id': '37i9dQZF1DXcBWIGoYBM5M',
            'name': name,
            if (owner != null) 'subtitle': owner,
            'coverArt': {
              'sources': [
                {'url': cover},
              ],
            },
            'trackList': tracks,
          },
        },
      },
    },
  },
};

Map<String, dynamic> _track(String title, String artist, int ms) => {
  'uri': 'spotify:track:x',
  'title': title,
  'subtitle': artist,
  'duration': ms,
  'entityType': 'track',
};

String _html(Object nextData) =>
    '<html><body><script id="__NEXT_DATA__" type="application/json">'
    '${jsonEncode(nextData)}</script></body></html>';

SpotifyImportService _service(Object body, {int status = 200}) =>
    SpotifyImportService(
      client: MockClient((_) async => http.Response(_html(body), status)),
    );

void main() {
  group('parseId', () {
    test('reads a share link', () {
      expect(
        SpotifyImportService.parseId(
          'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=abc',
        ),
        '37i9dQZF1DXcBWIGoYBM5M',
      );
    });

    test('reads a link with a locale prefix', () {
      expect(
        SpotifyImportService.parseId(
          'https://open.spotify.com/intl-id/playlist/37i9dQZF1DXcBWIGoYBM5M',
        ),
        '37i9dQZF1DXcBWIGoYBM5M',
      );
    });

    test('reads a spotify uri and a bare id', () {
      expect(
        SpotifyImportService.parseId('spotify:playlist:37i9dQZF1DXcBWIGoYBM5M'),
        '37i9dQZF1DXcBWIGoYBM5M',
      );
      expect(
        SpotifyImportService.parseId('37i9dQZF1DXcBWIGoYBM5M'),
        '37i9dQZF1DXcBWIGoYBM5M',
      );
    });

    test('rejects an album link and empty text', () {
      expect(
        SpotifyImportService.parseId(
          'https://open.spotify.com/album/0JGOiO34nwfUdDrD612dOp',
        ),
        isNull,
      );
      expect(SpotifyImportService.parseId('   '), isNull);
    });
  });

  group('fetch', () {
    test('reads name, artwork and tracks', () async {
      final playlist = await _service(
        _embed(
          name: 'Today\'s Top Hits',
          owner: 'Spotify',
          tracks: [
            _track('Getting Older', 'Billie Eilish', 244221),
            _track('Flower', 'Justice, SZA', 224877),
          ],
        ),
      ).fetch('37i9dQZF1DXcBWIGoYBM5M');

      expect(playlist.name, 'Today\'s Top Hits');
      expect(playlist.owner, 'Spotify');
      expect(playlist.coverUrl, 'https://i.scdn.co/image/abc');
      expect(playlist.tracks, hasLength(2));
      expect(
        playlist.tracks.first.duration,
        const Duration(milliseconds: 244221),
      );
      // Spotify joins featured artists with commas; the importer splits them.
      expect(playlist.tracks[1].artist, 'Justice, SZA');
    });

    test('falls back to visualIdentity artwork for albums', () async {
      final playlist = await _service({
        'props': {
          'pageProps': {
            'state': {
              'data': {
                'entity': {
                  'type': 'album',
                  'title': 'Happier Than Ever',
                  'visualIdentity': {
                    'image': [
                      {'url': 'https://small', 'maxWidth': 300},
                      {'url': 'https://large', 'maxWidth': 640},
                    ],
                  },
                  'trackList': [
                    _track('Getting Older', 'Billie Eilish', 244221),
                  ],
                },
              },
            },
          },
        },
      }).fetch('0JGOiO34nwfUdDrD612dOp');

      expect(playlist.name, 'Happier Than Ever');
      expect(playlist.coverUrl, 'https://large');
    });

    test('surfaces a friendly message for a 404 payload', () async {
      final service = _service({
        'props': {
          'pageProps': {'status': 404, 'title': 'Page not found'},
        },
      });

      await expectLater(
        service.fetch('1nppBnItVbrrJUSFPJ7B0O'),
        throwsA(
          isA<SpotifyImportException>().having(
            (e) => e.message,
            'message',
            contains('private or deleted'),
          ),
        ),
      );
    });

    test('surfaces a friendly message when the entity is missing', () async {
      final service = _service({
        'props': {'pageProps': {}},
      });

      await expectLater(
        service.fetch('x'),
        throwsA(isA<SpotifyImportException>()),
      );
    });
  });

  group('SpotifyImporter', () {
    YtMusicApi apiFor(Map<String, List<Map<String, dynamic>>> catalogue) =>
        YtMusicApi(
          client: MockClient((req) async {
            final query = jsonDecode(req.body)['query'] as String;
            final rows = <Map<String, dynamic>>[];
            catalogue.forEach((needle, result) {
              if (query.toLowerCase().contains(needle)) rows.addAll(result);
            });
            return http.Response(
              jsonEncode({
                'contents': {
                  'sectionListRenderer': {
                    'contents': [
                      {
                        'musicShelfRenderer': {'contents': rows},
                      },
                    ],
                  },
                },
              }),
              200,
            );
          }),
        );

    SpotifyPlaylist playlistOf(List<SpotifyTrack> tracks) => SpotifyPlaylist(
      id: 'p',
      name: 'P',
      owner: '',
      coverUrl: '',
      tracks: tracks,
    );

    test('matches a track and reports what is missing', () async {
      final api = apiFor({
        'getting older': [
          _row(
            id: 'aaaaaaaaaaa',
            title: 'Getting Older',
            artist: 'Billie Eilish',
            length: '4:04',
          ),
        ],
      });

      final result = await SpotifyImporter(api: api).run(
        playlistOf(const [
          SpotifyTrack(
            title: 'Getting Older',
            artist: 'Billie Eilish',
            duration: Duration(minutes: 4, seconds: 4),
          ),
          SpotifyTrack(
            title: 'Totally Unknown Song',
            artist: 'Nobody',
            duration: Duration(minutes: 3),
          ),
        ]),
      );

      expect(result.matched, 1);
      expect(result.songs.single.id, 'aaaaaaaaaaa');
      expect(result.missing.single.title, 'Totally Unknown Song');
      expect(result.total, 2);
    });

    test('prefers the release that has the same title', () async {
      final api = apiFor({
        'bad guy': [
          _row(
            id: 'aaaaaaaaaaa',
            title: 'bad guy (Live at Coachella)',
            artist: 'Billie Eilish',
            length: '3:30',
          ),
          _row(
            id: 'bbbbbbbbbbb',
            title: 'bad guy',
            artist: 'Billie Eilish',
            length: '3:14',
          ),
        ],
      });

      final result = await SpotifyImporter(api: api).run(
        playlistOf(const [
          SpotifyTrack(
            title: 'bad guy',
            artist: 'Billie Eilish',
            duration: Duration(minutes: 3, seconds: 14),
          ),
        ]),
      );

      expect(result.songs.single.id, 'bbbbbbbbbbb');
    });

    test('ignores user uploads (audio only)', () async {
      final api = apiFor({
        'some song': [
          {
            'musicResponsiveListItemRenderer': {
              'playlistItemData': {'videoId': 'ugcugcugcug'},
              ..._row(
                    id: 'ugcugcugcug',
                    title: 'Some Song',
                    artist: 'Artist',
                  )['musicResponsiveListItemRenderer']
                  as Map<String, dynamic>,
              'navigationEndpoint': {
                'watchEndpoint': {
                  'videoId': 'ugcugcugcug',
                  'watchEndpointMusicSupportedConfigs': {
                    'watchEndpointMusicConfig': {
                      'musicVideoType': 'MUSIC_VIDEO_TYPE_UGC',
                    },
                  },
                },
              },
            },
          },
        ],
      });

      final result = await SpotifyImporter(api: api).run(
        playlistOf(const [
          SpotifyTrack(
            title: 'Some Song',
            artist: 'Artist',
            duration: Duration.zero,
          ),
        ]),
      );

      expect(result.songs, isEmpty);
      expect(result.missing, hasLength(1));
    });

    test('rejects karaoke and tribute versions', () async {
      final api = apiFor({
        'one dance': [
          _row(
            id: 'karaokekara',
            title: 'One Dance (Originally Performed by Drake) (feat. Wizkid)',
            artist: 'Sunfly Karaoke',
            length: '2:53',
          ),
          _row(
            id: 'realdrake01',
            title: 'One Dance',
            artist: 'Drake',
            length: '2:53',
          ),
        ],
      });

      final result = await SpotifyImporter(api: api).run(
        playlistOf(const [
          SpotifyTrack(
            title: 'One Dance',
            artist: 'Drake, Wizkid, Kyla',
            duration: Duration(minutes: 2, seconds: 53),
          ),
        ]),
      );

      expect(result.songs.single.id, 'realdrake01');
    });

    test(
      'rejects a bootleg that only shares part of the artist name',
      () async {
        final api = apiFor({
          'bounce back': [
            _row(
              id: 'bootleg0001',
              title: 'Bounce Back',
              artist: 'BIG \$MOAK',
              length: '3:37',
            ),
          ],
        });

        final result = await SpotifyImporter(api: api).run(
          playlistOf(const [
            SpotifyTrack(
              title: 'Bounce Back',
              artist: 'Big Sean',
              duration: Duration(minutes: 3, seconds: 37),
            ),
          ]),
        );

        expect(result.songs, isEmpty);
        expect(result.missing.single.title, 'Bounce Back');
      },
    );
  });
}
