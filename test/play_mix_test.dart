import 'dart:convert';

import 'package:aria/models/song.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Song _song(String id) => Song(
  id: id,
  title: 'Song $id',
  artist: 'Artist',
  album: 'Album',
  imageUrl: '',
  duration: const Duration(seconds: 180),
);

Map<String, dynamic> _panel(String id, String title) => {
  'playlistPanelVideoRenderer': {
    'videoId': id,
    'title': {
      'runs': [
        {'text': title},
      ],
    },
    'longBylineText': {
      'runs': [
        {'text': 'Radio Artist • Radio Album'},
      ],
    },
    'lengthText': {'simpleText': '3:00'},
  },
};

/// A `next` response carrying [radioIds] as the song's radio queue.
MockClient _radioClient(List<String> radioIds) => MockClient((req) async {
  if (req.url.path.endsWith('/next')) {
    return http.Response.bytes(
      utf8.encode(
        jsonEncode({
          'contents': {
            'singleColumnMusicWatchNextResultsRenderer': {
              'tabbedRenderer': {
                'watchNextTabbedResultsRenderer': {
                  'tabs': [
                    {
                      'tabRenderer': {
                        'content': {
                          'musicQueueRenderer': {
                            'content': {
                              'playlistPanelRenderer': {
                                'contents': [
                                  for (final id in radioIds) _panel(id, 'R $id'),
                                ],
                              },
                            },
                          },
                        },
                      },
                    },
                  ],
                },
              },
            },
          },
        }),
      ),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
  return http.Response('{}', 200);
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final list = [
    _song('a'),
    _song('b'),
    _song('c'),
    _song('d'),
    _song('e'),
  ];

  late PlayerController player;

  tearDown(() => player.dispose());

  test('the queue is the tapped run followed by its radio', () async {
    player = PlayerController(api: YtMusicApi(client: _radioClient(['r1', 'r2'])));

    await player.playMix(list[1], source: list);

    expect(player.queue.map((s) => s.id), ['b', 'c', 'd', 'r1', 'r2']);
    expect(player.current?.id, 'b');
  });

  test('rows above the tapped one never reach the queue', () async {
    player = PlayerController(api: YtMusicApi(client: _radioClient(['r1'])));

    await player.playMix(list[3], source: list);

    expect(player.queue.map((s) => s.id), ['d', 'e', 'r1']);
    expect(player.queue.map((s) => s.id), isNot(contains('a')));
  });

  test('an empty radio falls back to the rest of the list', () async {
    // Offline: no radio at all, so the tap must still produce a queue.
    player = PlayerController(
      api: YtMusicApi(
        client: MockClient((_) async => http.Response('{}', 200)),
      ),
    );

    await player.playMix(list[1], source: list);

    expect(player.queue.map((s) => s.id), ['b', 'c', 'd', 'e']);
    expect(player.current?.id, 'b');
  });

  test('a song outside the list still plays on its own', () async {
    player = PlayerController(
      api: YtMusicApi(
        client: MockClient((_) async => http.Response('{}', 200)),
      ),
    );

    await player.playMix(_song('zz'), source: list);

    expect(player.queue.map((s) => s.id), ['zz']);
  });

  test('shuffle skips the radio fetch entirely', () async {
    var nextCalls = 0;
    player = PlayerController(
      api: YtMusicApi(
        client: MockClient((req) async {
          if (req.url.path.endsWith('/next')) nextCalls++;
          return http.Response('{}', 200);
        }),
      ),
    );

    await player.playMix(list.first, source: list, shuffle: true);

    expect(nextCalls, 0);
  });

  test('the label survives into the player', () async {
    player = PlayerController(api: YtMusicApi(client: _radioClient(['r1'])));

    await player.playMix(list.first, source: list, label: 'Search: tulus');

    expect(player.sourceLabel, 'Search: tulus');
  });
}
