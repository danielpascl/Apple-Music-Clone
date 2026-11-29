import 'dart:async';
import 'dart:convert';

import 'package:aria/models/song.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

import 'fake_just_audio_platform.dart';

class _PendingPlay implements PlaybackStarter {
  int calls = 0;

  @override
  Future<void> play() {
    calls++;
    return Completer<void>().future;
  }
}

Song _song(String id) => Song(
  id: id,
  title: 'Song $id',
  artist: 'Artist',
  album: 'Album',
  imageUrl: '',
  duration: const Duration(seconds: 180),
);

http.Response _json(Map<String, dynamic> body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json'},
);

http.Response _playerResponse() => _json({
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

http.Response _radioResponse(List<String> ids) => _json({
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
                          for (final id in ids)
                            {
                              'playlistPanelVideoRenderer': {
                                'videoId': id,
                                'title': {
                                  'runs': [
                                    {'text': 'R $id'},
                                  ],
                                },
                                'longBylineText': {
                                  'runs': [
                                    {'text': 'Radio Artist • Radio Album'},
                                  ],
                                },
                                'lengthText': {'simpleText': '3:00'},
                              },
                            },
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
});

MockClient _client(List<String> ids) => MockClient((req) async {
  if (req.url.path.endsWith('/player')) return _playerResponse();
  if (req.url.path.endsWith('/next')) return _radioResponse(ids);
  return http.Response('{}', 200);
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final radio = ['r1', 'r2', 'r3', 'r4', 'r5', 'r6', 'r7', 'r8'];
  final list = [_song('a'), _song('b'), _song('c'), _song('d'), _song('e')];

  late FakeJustAudioPlatform platform;
  late AudioPlayer audio;
  late PlayerController player;

  setUp(() async {
    platform = FakeJustAudioPlatform();
    JustAudioPlatform.instance = platform;
    audio = AudioPlayer(androidApplyAudioAttributes: false);
    player = PlayerController(
      api: YtMusicApi(client: _client(radio)),
      player: audio,
    );
    player.bind();
  });

  tearDown(() async {
    player.dispose();
    await audio.dispose();
  });

  test(
    'a mix at its last child refills instead of wrapping to the first',
    () async {
      var nextCalls = 0;
      final tailPlayer = PlayerController(
        api: YtMusicApi(
          client: MockClient((req) async {
            if (req.url.path.endsWith('/player')) return _playerResponse();
            if (req.url.path.endsWith('/next')) {
              return nextCalls++ == 0
                  ? _radioResponse(radio)
                  : _radioResponse(['x1', 'x2', 'x3']);
            }
            return http.Response('{}', 200);
          }),
        ),
        player: audio,
      );
      addTearDown(tailPlayer.dispose);
      tailPlayer.bind();

      await tailPlayer.playMix(list[1], source: list, label: 'Search');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final fake = platform.players.values.single;
      fake.currentIndex = fake.children.length - 1;
      fake.emitCompleted();
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(tailPlayer.current?.id, 'x1');
      expect(tailPlayer.currentIndex, fake.children.length - 3);
    },
  );

  test(
    'a never-ending play future does not strand the mix on its seeds',
    () async {
      final starter = _PendingPlay();
      final blocked = PlayerController(
        api: YtMusicApi(client: _client(radio)),
        player: audio,
        playbackStarter: starter,
      );
      addTearDown(blocked.dispose);
      blocked.bind();

      await blocked.playMix(list[1], source: list, label: 'Search');

      expect(starter.calls, greaterThan(0));
      expect(
        blocked.queue.map((s) => s.id),
        ['b', 'c', 'd', ...radio],
        reason: 'the radio must fill even though play() has not completed',
      );
    },
  );

  test('radio fills the real platform sequence past the three seeds', () async {
    await player.playMix(list[1], source: list, label: 'Search');
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final fake = platform.players.values.single;
    expect(
      player.queue.map((s) => s.id),
      ['b', 'c', 'd', ...radio],
      reason: 'the queue must grow beyond the three seeds',
    );
    expect(
      fake.children.length,
      player.queue.length,
      reason: 'the platform must actually know about the new children',
    );
    expect(fake.insertCalls, greaterThan(0));
  });

  test('repeated next walks into the radio instead of wrapping', () async {
    await player.playMix(list[1], source: list, label: 'Search');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final fake = platform.players.values.single;

    final seen = <String>[player.current!.id];
    for (var i = 0; i < 5; i++) {
      await player.next();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      seen.add(player.current!.id);
    }

    expect(seen, ['b', 'c', 'd', 'r1', 'r2', 'r3']);
    expect(fake.indices.last, 5);
  });

  test(
    'a completed event with a next child advances instead of restarting',
    () async {
      await player.playMix(list[1], source: list, label: 'Search');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final fake = platform.players.values.single;

      fake.emitCompleted();
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(player.current?.id, 'c');
      expect(player.currentIndex, 1);
    },
  );

  test('a completed event at a middle child advances', () async {
    await player.playMix(list[1], source: list, label: 'Search');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final fake = platform.players.values.single;

    fake.currentIndex = 2;
    fake.emitCompleted();
    await Future<void>.delayed(const Duration(milliseconds: 60));

    expect(player.current?.id, 'r1');
  });

  test('a failed platform insert self-heals so next still advances', () async {
    platform.failInserts = true;
    await player.playMix(list[1], source: list, label: 'Search');
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final fake = platform.players.values.single;

    expect(player.queue.map((s) => s.id), ['b', 'c', 'd', ...radio]);
    expect(
      fake.children.length,
      player.queue.length,
      reason: 'resync must rebuild the platform children after a failed insert',
    );

    final seen = <String>[player.current!.id];
    for (var i = 0; i < 4; i++) {
      await player.next();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      seen.add(player.current!.id);
    }
    expect(seen, ['b', 'c', 'd', 'r1', 'r2']);
  });

  test('retry reloads the source after a native load failure', () async {
    platform.setFailLoads(true);
    await player.playSong(_song('a'), queue: list);

    expect(player.error, 'Playback failed');
    expect(platform.totalLoadCalls, 1);

    platform.setFailLoads(false);
    final before = platform.totalLoadCalls;
    await player.retry();

    expect(player.error, isNull);
    expect(
      platform.totalLoadCalls,
      greaterThan(before),
      reason: 'retry must re-run the native load for the same current track',
    );
    expect(
      player.queue.map((s) => s.id),
      list.map((s) => s.id),
      reason: 'retry must not throw away the queue',
    );
  });

  test('a failed load can rebuild the player and preserve playback', () async {
    platform.setFailLoads(true);
    await player.playSong(_song('a'), queue: list);
    expect(player.error, 'Playback failed');

    final replacement = AudioPlayer(androidApplyAudioAttributes: false);
    final loadsBefore = platform.totalLoadCalls;
    platform.setFailLoads(false);
    await player.replacePlayer(replacement);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(player.error, isNull);
    expect(
      platform.totalLoadCalls,
      greaterThan(loadsBefore),
      reason: 'the replacement player must reload the current source',
    );
    expect(player.queue.map((s) => s.id), list.map((s) => s.id));
    expect(player.isPlaying, isTrue);
    expect(platform.players, isNotEmpty);
  });

  test('replaying the current song resumes instead of restarting it', () async {
    await player.playMix(list[1], source: list, label: 'Search');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final fake = platform.players.values.single;

    await player.seek(const Duration(seconds: 37));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final before = fake.indices.length;

    await player.playSong(player.current!, queue: player.order);
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(
      fake.indices.length,
      before,
      reason: 'replaying the current media item must not seek back to zero',
    );
  });
}
