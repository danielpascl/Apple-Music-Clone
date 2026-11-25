import 'dart:convert';

import 'package:aria/models/mood_genre.dart';
import 'package:aria/models/podcast.dart';
import 'package:aria/models/song.dart';
import 'package:aria/services/library_store.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:aria/ui/screens/moods_screen.dart';
import 'package:aria/ui/widgets/episode_row.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

Map<String, dynamic> _thumb(String url) => {
  'thumbnails': [
    {'url': url, 'width': 400, 'height': 225},
  ],
};

Map<String, dynamic> _tile(String name, String params, {int? color}) => {
  'musicNavigationButtonRenderer': {
    'buttonText': _runs(name),
    'clickCommand': {
      'browseEndpoint': {
        'browseId': 'FEmusic_moods_and_genres_category',
        'params': params,
      },
    },
    if (color != null) 'solid': {'leftStripeColor': color},
  },
};

Map<String, dynamic> _grid(String title, List<Map<String, dynamic>> items) => {
  'gridRenderer': {
    'header': {
      'gridHeaderRenderer': {'title': _runs(title)},
    },
    'items': items,
  },
};

Map<String, dynamic> _songRow(String id, String title, String artist) => {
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
    'thumbnail': {
      'musicThumbnailRenderer': _thumb('https://i.ytimg.com/vi/$id/hq.jpg'),
    },
  },
};

Map<String, dynamic> _twoRow(String browseId, String title, String subtitle) =>
    {
      'musicTwoRowItemRenderer': {
        'title': _runs(title),
        'subtitle': _runs(subtitle),
        'navigationEndpoint': {
          'browseEndpoint': {'browseId': browseId},
        },
        'thumbnailRenderer': {
          'musicThumbnailRenderer': _thumb(
            'https://i.ytimg.com/vi/$browseId/hq.jpg',
          ),
        },
      },
    };

Map<String, dynamic> _carousel(
  String title,
  List<Map<String, dynamic>> items, {
  bool shelf = false,
}) => shelf
    ? {
        'musicShelfRenderer': {'title': _runs(title), 'contents': items},
      }
    : {
        'musicCarouselShelfRenderer': {
          'header': {
            'musicCarouselShelfBasicHeaderRenderer': {'title': _runs(title)},
          },
          'contents': items,
        },
      };

Map<String, dynamic> _episodeRow(
  String videoId,
  String title, {
  String subtitle = '24 views • Nov 15',
  String duration = '9 min 6 sec',
}) => {
  'musicMultiRowListItemRenderer': {
    'title': _runs(title),
    'subtitle': _runs(subtitle),
    'description': _runs('Episode notes'),
    'onTap': {
      'watchEndpoint': {'videoId': videoId},
    },
    'thumbnail': {
      'musicThumbnailRenderer': _thumb(
        'https://i.ytimg.com/vi/$videoId/hq720.jpg',
      ),
    },
    'playbackProgress': {
      'musicPlaybackProgressRenderer': {
        'durationText': {
          'runs': [
            {'text': ' • '},
            {'text': duration},
          ],
        },
      },
    },
  },
};

Map<String, dynamic> _browseContents(List<Map<String, dynamic>> shelves) => {
  'contents': {
    'singleColumnBrowseResultsRenderer': {
      'tabs': [
        {
          'tabRenderer': {
            'content': {
              'sectionListRenderer': {'contents': shelves},
            },
          },
        },
      ],
    },
  },
};

Widget _moodsHarness(YtMusicApi api) => MultiProvider(
  providers: [
    Provider<YtMusicApi>.value(value: api),
    ChangeNotifierProvider<PlayerController>(
      create: (_) => PlayerController(api: api),
    ),
    ChangeNotifierProvider<LibraryStore>(create: (_) => LibraryStore()),
  ],
  child: const CupertinoApp(home: MoodsScreen()),
);

/// The hub spins a [CupertinoActivityIndicator] while it loads, so
/// `pumpAndSettle` would never return.
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  int steps = 60,
}) async {
  for (var i = 0; i < steps && !done(); i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  void usePhonePortrait(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  group('moods & genres parsing', () {
    test(
      'the hub keeps the catalogue groups, order and stripe colours',
      () async {
        final api = YtMusicApi(
          client: MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            expect(body['browseId'], 'FEmusic_moods_and_genres');
            return _json({
              'contents': {
                'singleColumnBrowseResultsRenderer': {
                  'tabs': [
                    {
                      'tabRenderer': {
                        'content': {
                          'sectionListRenderer': {
                            'contents': [
                              _grid('Moods & moments', [
                                _tile('Chill', 'p1', color: 0xFFA4C5FF),
                                _tile('Focus', 'p2'),
                              ]),
                              _grid('Genres', [
                                _tile('Pop', 'p3', color: 0xFFFF78FF),
                              ]),
                            ],
                          },
                        },
                      },
                    },
                  ],
                },
              },
            });
          }),
        );

        final tiles = await api.getMoodsAndGenres();

        expect(tiles.map((t) => t.name), ['Chill', 'Focus', 'Pop']);
        expect(tiles.map((t) => t.group), [
          'Moods & moments',
          'Moods & moments',
          'Genres',
        ]);
        expect(tiles.first.color, 0xFFA4C5FF);
        expect(tiles.first.hasColor, isTrue);
        // A tile without a published stripe must not claim a colour of its own.
        expect(tiles[1].hasColor, isFalse);
      },
    );

    test('the hub is fetched once and then served from cache', () async {
      var calls = 0;
      final api = YtMusicApi(
        client: MockClient((req) async {
          calls++;
          return _json({
            'contents': {
              'singleColumnBrowseResultsRenderer': {
                'tabs': [
                  {
                    'tabRenderer': {
                      'content': {
                        'sectionListRenderer': {
                          'contents': [
                            _grid('Genres', [
                              _tile('Pop', 'p1', color: 0xFF000001),
                            ]),
                          ],
                        },
                      },
                    },
                  },
                ],
              },
            },
          });
        }),
      );

      await api.getMoodsAndGenres();
      await api.getMoodsAndGenres();
      expect(calls, 1);
    });

    test('the hub is refetched after the language changes', () async {
      var calls = 0;
      final api = YtMusicApi(
        client: MockClient((req) async {
          calls++;
          return _json({
            'contents': {
              'singleColumnBrowseResultsRenderer': {
                'tabs': [
                  {
                    'tabRenderer': {
                      'content': {
                        'sectionListRenderer': {
                          'contents': [
                            _grid('Genres', [
                              _tile('Pop', 'p1', color: 0xFF000001),
                            ]),
                          ],
                        },
                      },
                    },
                  },
                ],
              },
            },
          });
        }),
        language: 'en',
      );

      await api.getMoodsAndGenres();
      api.language = 'id';
      await api.getMoodsAndGenres();
      expect(calls, 2);
    });

    test(
      'a genre page yields a playable song shelf plus its collections',
      () async {
        final api = YtMusicApi(
          client: MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            expect(body['browseId'], 'FEmusic_moods_and_genres_category');
            expect(body['params'], 'popParams');
            return _json(
              _browseContents([
                _carousel('Songs', [
                  _songRow('vid00000001', 'Lagu Satu', 'Artis Satu'),
                  _songRow('vid00000002', 'Lagu Dua', 'Artis Dua'),
                ], shelf: true),
                _carousel('Featured playlists', [
                  _twoRow(
                    'VLplaylist1',
                    'Hits Pop ',
                    'Playlist • YouTube Music',
                  ),
                ]),
              ]),
            );
          }),
        );

        final page = await api.getMoodGenrePage(
          const MoodGenre(name: 'Pop', params: 'popParams'),
        );

        expect(page.songs.map((s) => s.title), ['Lagu Satu', 'Lagu Dua']);
        expect(page.shelves, hasLength(1));
        expect(page.shelves.first.title, 'Featured playlists');
        // Titles carry a trailing space in the payload; it must not reach a card.
        expect(page.shelves.first.items.first.title, 'Hits Pop');
        expect(page.isEmpty, isFalse);
      },
    );

    test(
      'a mood page without songs still returns its playlist shelves',
      () async {
        final api = YtMusicApi(
          client: MockClient(
            (_) async => _json(
              _browseContents([
                _carousel('Chill classics', [
                  _twoRow('VLchill1', 'Chill Mix', 'Playlist • YouTube Music'),
                ]),
              ]),
            ),
          ),
        );

        final page = await api.getMoodGenrePage(
          const MoodGenre(name: 'Chill', params: 'chillParams'),
        );

        expect(page.songs, isEmpty);
        expect(page.shelves.single.items.single.title, 'Chill Mix');
      },
    );

    test('an empty page reads as empty rather than a broken page', () async {
      final api = YtMusicApi(
        client: MockClient((_) async => _json(_browseContents([]))),
      );

      final page = await api.getMoodGenrePage(
        const MoodGenre(name: 'Sleep', params: 'sleepParams'),
      );
      expect(page.isEmpty, isTrue);
    });
  });

  group('podcast parsing', () {
    test('search returns channels tagged so they route to the profile', () async {
      final api = YtMusicApi(
        client: MockClient((req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['query'], 'history');
          expect(body['params'], 'EgWKAQJYAWoKEAkQChAFEAMQBA%3D%3D');
          return _json({
            'contents': {
              'tabbedSearchResultsRenderer': {
                'tabs': [
                  {
                    'tabRenderer': {
                      'content': {
                        'sectionListRenderer': {
                          'contents': [
                            _carousel('Podcasts', [
                              {
                                'musicResponsiveListItemRenderer': {
                                  'flexColumns': [
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer':
                                          {'text': _runs('History Daily')},
                                    },
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer':
                                          {'text': _runs('Profile • @history')},
                                    },
                                  ],
                                  'thumbnail': {
                                    'musicThumbnailRenderer': _thumb(
                                      'https://yt3.googleusercontent.com/a',
                                    ),
                                  },
                                  'navigationEndpoint': {
                                    'browseEndpoint': {'browseId': 'UC123'},
                                  },
                                },
                              },
                            ], shelf: true),
                          ],
                        },
                      },
                    },
                  },
                ],
              },
            },
          });
        }),
      );

      final channels = await api.searchPodcasts('history');

      expect(channels, hasLength(1));
      expect(channels.first.id, 'podcast:UC123');
      expect(channels.first.title, 'History Daily');
      expect(channels.first.subtitle, 'Profile · @history');
    });

    test('an empty query never reaches the network', () async {
      var calls = 0;
      final api = YtMusicApi(
        client: MockClient((_) async {
          calls++;
          return _json({});
        }),
      );

      expect(await api.searchPodcasts('   '), isEmpty);
      expect(calls, 0);
    });

    test(
      'a channel yields its banner, subscriber count and episodes',
      () async {
        final api = YtMusicApi(
          client: MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            expect(body['browseId'], 'UC123');
            return _json({
              'header': {
                'musicVisualHeaderRenderer': {
                  'title': _runs('History Daily'),
                  'thumbnail': _thumb(
                    'https://yt3.googleusercontent.com/banner',
                  ),
                  'foregroundThumbnail': _thumb(
                    'https://yt3.googleusercontent.com/avatar',
                  ),
                  'subscriptionButton': {
                    'subscribeButtonRenderer': {
                      'subscriberCountText': _runs('14K'),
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
                          'sectionListRenderer': {
                            'contents': [
                              _carousel('Latest episodes', [
                                _episodeRow('ep000000001', 'The Fall of Rome'),
                                _episodeRow(
                                  'ep000000002',
                                  'A Short One',
                                  subtitle: '10 views • Nov 1',
                                  duration: '42 sec',
                                ),
                              ], shelf: true),
                              _carousel('Podcasts', [
                                _twoRow(
                                  'MPSPPL000001',
                                  'History Daily',
                                  'Podcast • History',
                                ),
                              ]),
                            ],
                          },
                        },
                      },
                    },
                  ],
                },
              },
            });
          }),
        );

        final channel = await api.getPodcastChannel('UC123');

        expect(channel, isNotNull);
        expect(channel!.name, 'History Daily');
        expect(channel.subscribers, '14K');
        expect(channel.bannerUrl, contains('banner'));
        expect(channel.avatarUrl, contains('avatar'));
        expect(channel.episodes, hasLength(2));
        expect(channel.episodes.first.date, 'Nov 15');
        // "9 min 6 sec" is a word duration, not a clock.
        expect(
          channel.episodes.first.song.duration,
          const Duration(minutes: 9, seconds: 6),
        );
        expect(
          channel.episodes.last.song.duration,
          const Duration(seconds: 42),
        );
        expect(channel.shows.single.id, startsWith('podcast:'));
        expect(channel.playlists, isEmpty);
        expect(channel.isEmpty, isFalse);
      },
    );

    test(
      'a show reads its header and episode shelf out of the first tab',
      () async {
        final api = YtMusicApi(
          client: MockClient(
            (_) async => _json({
              'contents': {
                'twoColumnBrowseResultsRenderer': {
                  'tabs': [
                    {
                      'tabRenderer': {
                        'content': {
                          'sectionListRenderer': {
                            'contents': [
                              {
                                'musicResponsiveHeaderRenderer': {
                                  'title': _runs('The Daily'),
                                  'straplineTextOne': _runs(
                                    'The New York Times',
                                  ),
                                  'description': _runs(
                                    'Twenty minutes, every day.',
                                  ),
                                  'thumbnail': {
                                    'musicThumbnailRenderer': _thumb(
                                      'https://i.ytimg.com/podcasts_artwork/x.jpg',
                                    ),
                                  },
                                },
                              },
                            ],
                          },
                        },
                      },
                    },
                  ],
                  'secondaryContents': {
                    'sectionListRenderer': {
                      'contents': [
                        _carousel('', [
                          _episodeRow('ep000000009', 'The Sunday Read'),
                        ], shelf: true),
                      ],
                    },
                  },
                },
              },
            }),
          ),
        );

        final show = await api.getPodcastShow('MPSPPL000009');

        expect(show, isNotNull);
        expect(show!.title, 'The Daily');
        expect(show.displayAuthor, 'The New York Times');
        expect(show.description, 'Twenty minutes, every day.');
        expect(show.episodes.single.song.id, 'ep000000009');
      },
    );

    test(
      'a page with no header reads as missing instead of throwing',
      () async {
        final api = YtMusicApi(
          client: MockClient((_) async => _json({'contents': {}})),
        );

        expect(await api.getPodcastShow('MPSPPL000000'), isNull);
        expect(await api.getPodcastChannel('UC000'), isNull);
      },
    );
  });

  group('moods hub screen', () {
    testWidgets('renders the groups and opens a tile', (tester) async {
      usePhonePortrait(tester);
      final api = YtMusicApi(
        client: MockClient((req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          if (body['browseId'] == 'FEmusic_moods_and_genres_category') {
            return _json(
              _browseContents([
                _carousel('Songs', [
                  _songRow('vid00000009', 'Lagu Pop', 'Artis Pop'),
                ], shelf: true),
              ]),
            );
          }
          return _json({
            'contents': {
              'singleColumnBrowseResultsRenderer': {
                'tabs': [
                  {
                    'tabRenderer': {
                      'content': {
                        'sectionListRenderer': {
                          'contents': [
                            _grid('Moods & moments', [
                              _tile('Chill', 'pChill', color: 0xFFA4C5FF),
                            ]),
                            _grid('Genres', [
                              _tile('Pop', 'pPop', color: 0xFFFF78FF),
                            ]),
                          ],
                        },
                      },
                    },
                  },
                ],
              },
            },
          });
        }),
      );

      await tester.pumpWidget(_moodsHarness(api));
      await _pumpUntil(tester, () => find.text('Chill').evaluate().isNotEmpty);

      expect(tester.takeException(), isNull);
      // The large title and the collapsed bar title are both laid out.
      expect(find.text('Browse'), findsWidgets);
      expect(find.text('Moods & moments'), findsOneWidget);
      expect(find.text('Genres'), findsOneWidget);

      await tester.tap(find.text('Pop'));
      await _pumpUntil(
        tester,
        () => find.text('Lagu Pop').evaluate().isNotEmpty,
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Lagu Pop'), findsOneWidget);
      expect(find.text('1 song'), findsOneWidget);
    });

    testWidgets('a failed load offers a retry instead of a blank page', (
      tester,
    ) async {
      usePhonePortrait(tester);
      final api = YtMusicApi(
        client: MockClient((_) async => http.Response('{}', 500)),
      );

      await tester.pumpWidget(_moodsHarness(api));
      await _pumpUntil(
        tester,
        () => find.text('Try Again').evaluate().isNotEmpty,
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Couldn\'t load categories.'), findsOneWidget);
      expect(find.text('Try Again'), findsOneWidget);
    });
  });

  group('episode row', () {
    testWidgets('shows the date and a word duration', (tester) async {
      final episode = PodcastEpisode(
        song: Song(
          id: 'ep1',
          title: 'The Fall of Rome',
          artist: 'History Daily',
          album: '',
          imageUrl: '',
          duration: const Duration(minutes: 9, seconds: 6),
        ),
        date: 'Nov 15',
      );

      await tester.pumpWidget(
        CupertinoApp(
          home: CupertinoPageScaffold(child: EpisodeRow(episode: episode)),
        ),
      );

      expect(find.text('The Fall of Rome'), findsOneWidget);
      expect(find.text('Nov 15 · 9 min'), findsOneWidget);
    });

    testWidgets('rounds a long episode to hours and minutes', (tester) async {
      final episode = PodcastEpisode(
        song: Song(
          id: 'ep2',
          title: 'A Very Long One',
          artist: 'History Daily',
          album: '',
          imageUrl: '',
          duration: const Duration(hours: 1, minutes: 12),
        ),
      );

      await tester.pumpWidget(
        CupertinoApp(
          home: CupertinoPageScaffold(child: EpisodeRow(episode: episode)),
        ),
      );

      expect(find.text('1 hr 12 min'), findsOneWidget);
    });
  });
}
