import 'dart:convert';

import 'package:aria/models/collection.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> _text(String value) => {
  'runs': [
    {'text': value},
  ],
};

Map<String, dynamic> _column(String value) => {
  'musicResponsiveListItemFlexColumnRenderer': {'text': _text(value)},
};

Map<String, dynamic> _row({
  required String id,
  required String title,
  String artist = 'Penyanyi',
  String album = 'Album',
  String? length,
  String? videoType,
  String? albumId,
  String? artistId,
}) => {
  'musicResponsiveListItemRenderer': {
    'playlistItemData': {'videoId': id},
    'flexColumns': [_column(title), _column('$artist • $album')],
    if (length != null)
      'fixedColumns': [
        {
          'musicResponsiveListItemFixedColumnRenderer': {'text': _text(length)},
        },
      ],
    'thumbnail': {
      'musicThumbnailRenderer': {
        'thumbnail': {
          'thumbnails': [
            {'url': 'https://i.ytimg.com/vi/$id/hqdefault.jpg'},
          ],
        },
      },
    },
    'navigationEndpoint': {
      'watchEndpoint': {
        'videoId': id,
        if (videoType != null)
          'watchEndpointMusicSupportedConfigs': {
            'watchEndpointMusicConfig': {'musicVideoType': videoType},
          },
      },
      if (albumId != null) 'browseEndpoint': {'browseId': albumId},
      if (artistId != null) 'browseEndpoint': {'browseId': artistId},
    },
  },
};

Map<String, dynamic> _twoRow(String browseId, String title) => {
  'musicTwoRowItemRenderer': {
    'title': _text(title),
    'navigationEndpoint': {
      'browseEndpoint': {'browseId': browseId},
    },
  },
};

Map<String, dynamic> _carousel(
  String title,
  List<Map<String, dynamic>> items,
) => {
  'musicCarouselShelfRenderer': {
    'header': {
      'musicCarouselShelfBasicHeaderRenderer': {'title': _text(title)},
    },
    'contents': items,
  },
};

Map<String, dynamic> _panel({
  required String id,
  required String title,
  String byline = 'Penyanyi • Album • 2026',
  String? length,
  String? videoType,
}) => {
  'playlistPanelVideoRenderer': {
    'videoId': id,
    'title': _text(title),
    'longBylineText': _text(byline),
    if (length != null) 'lengthText': _text(length),
    'thumbnail': {
      'thumbnails': [
        {'url': 'https://i.ytimg.com/vi/$id/hqdefault.jpg'},
      ],
    },
    if (videoType != null)
      'navigationEndpoint': {
        'watchEndpoint': {
          'videoId': id,
          'watchEndpointMusicSupportedConfigs': {
            'watchEndpointMusicConfig': {'musicVideoType': videoType},
          },
        },
      },
  },
};

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json'},
);

void main() {
  test(
    'lyrics are found through the page-type tab and keep their breaks',
    () async {
      final paths = <String>[];

      final client = MockClient((req) async {
        paths.add(req.url.path);
        final body = jsonDecode(req.body) as Map<String, dynamic>;

        if (req.url.path.endsWith('/next')) {
          // The tab title is translated, so the browse id has to be found by
          // page type instead of by matching the word "Lyrics".
          expect(body['enableLyrics'], isTrue);
          return _json({
            'contents': [
              {
                'tabRenderer': {
                  'title': _text('Lirik'),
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

        expect(body['browseId'], 'MPLYt_song0000001');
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
                    'footer': _text('Sumber: LyricFind'),
                  },
                },
              ],
            },
          },
        });
      });

      final api = YtMusicApi(client: client, country: 'ID', language: 'id');
      final lyrics = await api.getLyrics('song0000001');

      expect(paths, ['/youtubei/v1/next', '/youtubei/v1/browse']);
      expect(lyrics, isNotNull);
      expect(lyrics!.lines, ['Bait pertama', 'Bait kedua']);
      expect(lyrics.attribution, 'Sumber: LyricFind');
      expect(lyrics.isEmpty, isFalse);
    },
  );

  test(
    'a track without a lyrics tab yields nothing instead of throwing',
    () async {
      final client = MockClient((req) async {
        return _json({
          'contents': [
            _carousel('Rekomendasi', [_twoRow('MPREalbum01', 'Album')]),
          ],
        });
      });

      final api = YtMusicApi(client: client);
      expect(await api.getLyrics('instrumental1'), isNull);
    },
  );

  test('getGenreChart uses the first shelf that parses into songs', () async {
    // Under hl=id the song shelf is titled "Lagu", not "Songs", so a literal
    // title match found nothing and the whole genre chart resolved to null.
    final client = MockClient((req) async {
      return _json({
        'contents': [
          _carousel('Playlist unggulan', [_twoRow('VLPLplaylist', 'Playlist')]),
          _carousel('Lagu', [
            _row(id: 'song0000001', title: 'Lagu Satu'),
            _row(id: 'song0000002', title: 'Lagu Dua'),
          ]),
        ],
      });
    });

    final api = YtMusicApi(client: client, country: 'ID', language: 'id');
    final chart = await api.getGenreChart(api.genreCard('Pop')!);

    expect(chart, isNotNull);
    expect(chart!.songs.map((s) => s.title), ['Lagu Satu', 'Lagu Dua']);
    expect(chart.songCount, 2);
  });

  test('a genre card adopts the artwork of its current number one', () async {
    final client = MockClient((req) async {
      return _json({
        'contents': [
          _carousel('Lagu', [_row(id: 'song0000001', title: 'Lagu Satu')]),
        ],
      });
    });

    final api = YtMusicApi(client: client, country: 'ID', language: 'id');
    final seeded = api.genreCard('Pop')!;
    final chart = await api.getGenreChart(seeded);

    // The page header shows the top song's cover, and the shelf tile picks it
    // up on the next build instead of staying on its static seed.
    expect(
      chart!.imageUrl,
      'https://i.ytimg.com/vi/song0000001/maxresdefault.jpg',
    );
    expect(api.genreCard('Pop')!.imageUrl, chart.imageUrl);
    expect(api.genreCard('Pop')!.imageUrl, isNot(seeded.imageUrl));
  });

  test('searchSongs drops user uploads but keeps released tracks', () async {
    final client = MockClient((req) async {
      return _json({
        'contents': [
          _row(
            id: 'atv00000001',
            title: 'Official Audio',
            videoType: 'MUSIC_VIDEO_TYPE_ATV',
          ),
          _row(
            id: 'ugc00000001',
            title: 'Lyric Video Upload',
            videoType: 'MUSIC_VIDEO_TYPE_UGC',
          ),
          _row(
            id: 'omv00000001',
            title: 'Official Video',
            videoType: 'MUSIC_VIDEO_TYPE_OMV',
          ),
          _row(
            id: 'pod00000001',
            title: 'Podcast Episode',
            videoType: 'MUSIC_VIDEO_TYPE_PODCAST_EPISODE',
          ),
        ],
      });
    });

    final api = YtMusicApi(client: client);
    final songs = await api.searchSongs('anything');

    expect(songs.map((s) => s.title), ['Official Audio', 'Official Video']);
  });

  test('durations written with a period separator are parsed', () async {
    // YouTube Music renders "3.33" instead of "3:33" in some locales, which
    // used to leave every Indonesian track at Duration.zero and leak the raw
    // duration into the album field.
    final client = MockClient((req) async {
      return _json({
        'contents': [
          _row(
            id: 'song0000001',
            title: 'Bertahan Lama',
            artist: 'Penyanyi',
            album: 'Album',
            length: '3.33',
          ),
          _row(
            id: 'song0000002',
            title: 'Panjang',
            artist: 'Penyanyi',
            album: 'Album',
            length: '1.02.05',
          ),
        ],
      });
    });

    final api = YtMusicApi(client: client, country: 'ID', language: 'id');
    final songs = await api.searchSongs('apapun');

    expect(songs[0].duration, const Duration(minutes: 3, seconds: 33));
    expect(songs[0].album, 'Album');
    expect(songs[1].duration, const Duration(hours: 1, minutes: 2, seconds: 5));
  });

  test('a duration inside the byline column is still read', () async {
    // Search rows carry no fixedColumns at all: the duration sits at the end
    // of the byline ("Artist • Album • 3.29"). The byline parser strips it
    // out, which used to leave every searched song at Duration.zero.
    final client = MockClient((req) async {
      return _json({
        'contents': [
          {
            'musicResponsiveListItemRenderer': {
              'playlistItemData': {'videoId': 'song0000003'},
              'flexColumns': [
                _column('Housewife'),
                _column('Tate McRae • Housewife • 3.29'),
              ],
              'navigationEndpoint': {
                'watchEndpoint': {'videoId': 'song0000003'},
              },
            },
          },
        ],
      });
    });

    final api = YtMusicApi(client: client, country: 'ID', language: 'id');
    final songs = await api.searchSongs('apapun');

    expect(songs.single.duration, const Duration(minutes: 3, seconds: 29));
    expect(songs.single.artist, 'Tate McRae');
    expect(songs.single.album, 'Housewife');
  });

  test(
    'a station is built from the radio endpoint, not a replay of search',
    () async {
      final requests = <Map<String, dynamic>>[];

      final client = MockClient((req) async {
        final path = req.url.path;
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        requests.add({'path': path, ...body});

        if (path.endsWith('/next')) {
          return _json({
            'contents': {
              'playlistPanelRenderer': {
                'contents': [
                  _panel(
                    id: 'radio000001',
                    title: 'Radio Satu',
                    length: '3.33',
                    videoType: 'MUSIC_VIDEO_TYPE_ATV',
                  ),
                  _panel(
                    id: 'radio000002',
                    title: 'Radio Dua',
                    byline: 'Penyanyi Lain • Album Lain • 2025',
                    videoType: 'MUSIC_VIDEO_TYPE_UGC',
                  ),
                ],
              },
            },
          });
        }

        return _json({
          'contents': [
            _row(id: 'seed0000001', title: 'Seed Song', artist: 'Seed Artist'),
          ],
        });
      });

      final api = YtMusicApi(client: client);
      final station = await api.getCollection(
        const Collection(
          id: 'station:pop hits',
          title: 'Pop Hits',
          kind: CollectionKind.station,
          query: 'pop hits',
        ),
      );
      expect(station, isNotNull);

      final radioCall = requests.firstWhere((r) => r['path'].endsWith('/next'));
      expect(radioCall['playlistId'], 'RDAMVMseed0000001');
      expect(radioCall['isAudioOnly'], isTrue);

      final songs = station!.songs;
      // The UGC panel entry is dropped; byline parts fill artist and album.
      expect(songs.map((s) => s.title), ['Radio Satu']);
      expect(songs.single.artist, 'Penyanyi');
      expect(songs.single.album, 'Album');
      expect(songs.single.duration, const Duration(minutes: 3, seconds: 33));
    },
  );
}
