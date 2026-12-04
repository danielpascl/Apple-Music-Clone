import 'dart:convert';

import 'package:aria/models/song.dart';
import 'package:aria/services/playback_memory.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_just_audio_platform.dart';

Song _song(String id) => Song(
  id: id,
  title: 'Song $id',
  artist: 'Artist',
  album: 'Album',
  imageUrl: '',
  duration: const Duration(seconds: 200),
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

YtMusicApi _api() => YtMusicApi(
  client: MockClient((req) async {
    if (req.url.path.endsWith('/player')) return _playerResponse();
    return http.Response('{}', 200);
  }),
);

PlaybackState _state() => PlaybackState(
  queue: [_song('a'), _song('b'), _song('c')],
  order: [_song('b'), _song('c'), _song('a')],
  index: 1,
  position: const Duration(seconds: 42),
  shuffle: true,
  repeat: 'all',
  label: 'Search',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PlaybackState', () {
    test('survives a JSON round trip', () {
      final state = _state();
      final back = PlaybackState.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(jsonEncode(state.toJson())) as Map,
        ),
      );

      expect(back, isNotNull);
      expect(back!.queue.map((s) => s.id), ['a', 'b', 'c']);
      expect(back.order.map((s) => s.id), ['b', 'c', 'a']);
      expect(back.index, 1);
      expect(back.position, const Duration(seconds: 42));
      expect(back.shuffle, isTrue);
      expect(back.repeat, 'all');
      expect(back.label, 'Search');
      // The restored position must point at the shuffled row, not the raw one.
      expect(back.current?.id, 'c');
    });

    test('a missing label stays missing instead of becoming "null"', () {
      final state = PlaybackState(
        queue: [_song('a')],
        order: [_song('a')],
        index: 0,
        position: Duration.zero,
        shuffle: false,
        repeat: 'off',
      );

      expect(state.toJson().containsKey('label'), isFalse);
      expect(PlaybackState.fromJson(state.toJson())!.label, isNull);
    });

    test('an empty or unreadable queue yields nothing to restore', () {
      expect(PlaybackState.fromJson(const {}), isNull);
      expect(PlaybackState.fromJson(const {'queue': 'not a list'}), isNull);
      expect(PlaybackState.fromJson(const {'queue': <Object>[]}), isNull);
    });

    test('an out-of-range index has no current track', () {
      final state = PlaybackState(
        queue: [_song('a')],
        order: [_song('a')],
        index: 7,
        position: Duration.zero,
        shuffle: false,
        repeat: 'off',
      );

      expect(state.current, isNull);
    });
  });

  group('PlaybackMemory', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('writes, reads back and clears the session', () async {
      final memory = PlaybackMemory();

      expect(await memory.load(), isNull);

      await memory.save(_state());
      final loaded = await memory.load();
      expect(loaded!.current?.id, 'c');
      expect(loaded.position, const Duration(seconds: 42));

      await memory.save(null);
      expect(await memory.load(), isNull);
    });

    test('a row written by an older build is ignored', () async {
      SharedPreferences.setMockInitialValues({'aria.playback': '{not json'});

      expect(await PlaybackMemory().load(), isNull);
    });
  });

  group('PlayerController session', () {
    late FakeJustAudioPlatform platform;
    late AudioPlayer audio;
    late PlayerController player;

    setUp(() {
      platform = FakeJustAudioPlatform();
      JustAudioPlatform.instance = platform;
      audio = AudioPlayer(androidApplyAudioAttributes: false);
      player = PlayerController(api: _api(), player: audio);
      player.bind();
    });

    tearDown(() async {
      player.dispose();
      await audio.dispose();
    });

    test('nothing played means nothing to remember', () {
      expect(player.snapshot(), isNull);
    });

    test('the snapshot mirrors the live queue and modes', () async {
      final queue = [_song('a'), _song('b'), _song('c')];
      player.setRepeat(RepeatMode.all);
      await player.playSong(queue[1], queue: queue, label: 'Search');

      final snapshot = player.snapshot()!;
      expect(snapshot.queue.map((s) => s.id), ['a', 'b', 'c']);
      expect(snapshot.order.map((s) => s.id), ['a', 'b', 'c']);
      expect(snapshot.index, 1);
      expect(snapshot.shuffle, isFalse);
      expect(snapshot.repeat, 'all');
      expect(snapshot.label, 'Search');
    });

    test('restore rebuilds the queue paused at the saved point', () async {
      await player.restore(_state());
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(player.queue.map((s) => s.id), ['a', 'b', 'c']);
      expect(player.order.map((s) => s.id), ['b', 'c', 'a']);
      expect(player.current?.id, 'c');
      expect(player.currentIndex, 1);
      expect(player.shuffleEnabled, isTrue);
      expect(player.repeatMode, RepeatMode.all);
      expect(player.sourceLabel, 'Search');
      // The bar comes back ready to resume, not already playing.
      expect(player.isPlaying, isFalse);
      expect(player.position, const Duration(seconds: 42));

      final fake = platform.players.values.single;
      expect(fake.children.length, 3);
      expect(fake.playCalls, 0);
    });

    test('restoring an empty session leaves the player untouched', () async {
      await player.restore(
        const PlaybackState(
          queue: [],
          order: [],
          index: 0,
          position: Duration.zero,
          shuffle: false,
          repeat: 'off',
        ),
      );

      expect(player.hasQueue, isFalse);
      expect(platform.players.isEmpty, isTrue);
    });

    test('a track change announces once, while a seek stays quiet', () async {
      var changes = 0;
      player.onTrackChanged = () => changes++;

      final queue = [_song('a'), _song('b')];
      await player.playSong(queue.first, queue: queue);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(changes, 1);

      await player.seek(const Duration(seconds: 30));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(changes, 1, reason: 'seeking within a track is not a new track');

      await player.next();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(changes, 2);
    });
  });
}
