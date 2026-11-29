import 'dart:async';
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
http.Response _radioResponse(List<String> radioIds) => http.Response.bytes(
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

MockClient _radioClient(List<String> radioIds) => MockClient((req) async {
  if (req.url.path.endsWith('/next')) return _radioResponse(radioIds);
  return http.Response('{}', 200);
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final list = [_song('a'), _song('b'), _song('c'), _song('d'), _song('e')];

  late PlayerController player;

  tearDown(() => player.dispose());

  test('the queue is the tapped run followed by its radio', () async {
    player = PlayerController(
      api: YtMusicApi(client: _radioClient(['r1', 'r2'])),
    );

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

  test('a radio call that never answers does not hold up playback', () async {
    // The tap used to await the radio before playing anything, so a stalled
    // request meant up to 20 s of a player showing a track that never started.
    // This is the exact shape of "music will not play at all".
    final stalled = Completer<http.Response>();
    var nextCalls = 0;
    player = PlayerController(
      api: YtMusicApi(
        client: MockClient((req) {
          if (req.url.path.endsWith('/next')) {
            nextCalls++;
            return stalled.future;
          }
          return Future.value(http.Response('{}', 200));
        }),
      ),
    );

    // Deliberately not awaited: the call is expected to still be waiting on the
    // radio while the tapped track is already queued and current.
    final run = player.playMix(list[1], source: list);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(nextCalls, 1, reason: 'the radio should have been requested');
    expect(player.current?.id, 'b', reason: 'the tapped track must be current');
    expect(
      player.queue.map((s) => s.id),
      ['b', 'c', 'd'],
      reason: 'the seeds play first, the radio only extends behind them',
    );

    stalled.complete(_radioResponse(['r1']));
    await run;

    expect(player.queue.map((s) => s.id), ['b', 'c', 'd', 'r1']);
  });

  test(
    'a late radio never touches a queue the listener moved on from',
    () async {
      // Tap "b", then tap "d" before "b"'s radio lands. The stale response must
      // not append b's neighbours to d's queue.
      final slow = <String, Completer<http.Response>>{};
      player = PlayerController(
        api: YtMusicApi(
          client: MockClient((req) {
            if (req.url.path.endsWith('/next')) {
              final body = req.body;
              final id = body.contains('b') ? 'b' : 'd';
              return (slow[id] ??= Completer<http.Response>()).future;
            }
            return Future.value(http.Response('{}', 200));
          }),
        ),
      );

      final first = player.playMix(list[1], source: list);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final second = player.playMix(list[3], source: list);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      slow['b']!.complete(_radioResponse(['stale']));
      await first;
      expect(
        player.queue.map((s) => s.id),
        isNot(contains('stale')),
        reason: 'the first tap was superseded',
      );

      slow['d']!.complete(_radioResponse(['fresh']));
      await second;
      expect(player.queue.map((s) => s.id), ['d', 'e', 'fresh']);
    },
  );

  test('re-tapping the same row still fills the mix past the seeds', () async {
    // The seed queue is equal to the live order on a re-tap, so playSong takes
    // its "just seek" shortcut and never bumps _mixToken. The radio must still
    // be fetched, otherwise the listener is stuck looping three songs.
    var nextCalls = 0;
    player = PlayerController(
      api: YtMusicApi(
        client: MockClient((req) {
          if (req.url.path.endsWith('/next')) {
            nextCalls++;
            return Future.value(_radioResponse(['r1', 'r2']));
          }
          return Future.value(http.Response('{}', 200));
        }),
      ),
    );

    await player.playMix(list[1], source: list);
    expect(player.queue.map((s) => s.id), ['b', 'c', 'd', 'r1', 'r2']);

    await player.playMix(list[1], source: list);
    expect(nextCalls, 2, reason: 'a fresh tap must request the radio again');
    expect(player.current?.id, 'b');
    expect(
      player.queue.map((s) => s.id),
      ['b', 'c', 'd', 'r1', 'r2'],
      reason: 'the existing radio must not be duplicated',
    );
  });

  test('a radio containing only seeds falls back to the source tail', () async {
    player = PlayerController(
      api: YtMusicApi(
        client: MockClient((req) {
          if (req.url.path.endsWith('/next')) {
            return Future.value(_radioResponse(['b', 'c', 'd']));
          }
          return Future.value(http.Response('{}', 200));
        }),
      ),
    );

    await player.playMix(list[1], source: list);
    expect(
      player.queue.map((s) => s.id),
      ['b', 'c', 'd', 'e'],
      reason: 'a seed-only radio must not leave a three-song loop',
    );
  });
}
