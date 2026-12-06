import 'dart:async';
import 'dart:convert';

import 'package:aria/models/song.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

import 'fake_just_audio_platform.dart';

/// Counts how often playback was (re)started without ever completing, which is
/// what the real `AudioPlayer.play()` does.
///
/// It still flips the player's own `playing` flag, because that is what
/// [AudioPlayer.play] does before it parks on the platform call — the
/// controller and these tests both read it.
class _PendingPlay implements PlaybackStarter {
  _PendingPlay(this.audio);

  final AudioPlayer audio;
  int calls = 0;

  @override
  Future<void> play() {
    calls++;
    unawaited(audio.play().catchError((Object _) {}));
    return Completer<void>().future;
  }
}

/// Stands in for `AudioSession.setActive`, which is the only way to learn that
/// a permanent focus loss is over.
class _FakeActivator {
  bool granted = true;
  int calls = 0;

  Future<bool> call() async {
    calls++;
    return granted;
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

final _beginPause = AudioInterruptionEvent(true, AudioInterruptionType.pause);
final _endPause = AudioInterruptionEvent(false, AudioInterruptionType.pause);
final _beginUnknown = AudioInterruptionEvent(
  true,
  AudioInterruptionType.unknown,
);
final _endUnknown = AudioInterruptionEvent(
  false,
  AudioInterruptionType.unknown,
);
final _beginDuck = AudioInterruptionEvent(true, AudioInterruptionType.duck);
final _endDuck = AudioInterruptionEvent(false, AudioInterruptionType.duck);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final radio = ['r1', 'r2', 'r3', 'r4'];
  final list = [_song('a'), _song('b'), _song('c'), _song('d'), _song('e')];

  late FakeJustAudioPlatform platform;
  late AudioPlayer audio;
  late PlayerController player;
  late _PendingPlay starter;
  late _FakeActivator activator;

  setUp(() async {
    platform = FakeJustAudioPlatform();
    JustAudioPlatform.instance = platform;
    audio = AudioPlayer(androidApplyAudioAttributes: false);
    starter = _PendingPlay(audio);
    activator = _FakeActivator();
    player = PlayerController(
      api: YtMusicApi(client: _client(radio)),
      player: audio,
      playbackStarter: starter,
      activator: activator.call,
    );
    player.bind();
  });

  tearDown(() async {
    player.dispose();
    await audio.dispose();
  });

  /// Puts a queue on the platform with the first track playing.
  Future<void> startPlaying() async {
    await player.playMix(list[1], source: list, label: 'Search');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(player.isPlaying, isTrue, reason: 'the harness must start playing');
  }

  test('a call that pauses the player resumes it once the call ends', () async {
    await startPlaying();
    expect(player.isPlaying, isTrue);
    final before = starter.calls;

    player.handleInterruption(_beginPause);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(player.isPlaying, isFalse, reason: 'the call must pause the track');

    player.handleInterruption(_endPause);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(player.isPlaying, isTrue, reason: 'the track must come back');
    expect(activator.calls, 1, reason: 'the focus has to be requested again');
    expect(starter.calls, before + 1, reason: 'playback restarts exactly once');
  });

  test('a permanent focus loss resumes when its end arrives', () async {
    await startPlaying();
    final before = starter.calls;

    player.handleInterruption(_beginUnknown);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(player.isPlaying, isFalse);

    player.handleInterruption(_endUnknown);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(player.isPlaying, isTrue);
    expect(starter.calls, before + 1);
  });

  test(
    'a permanent loss nothing announces resumes when the app returns',
    () async {
      await startPlaying();
      final before = starter.calls;

      // Android never reports the end of this one: the interrupting app keeps
      // the focus until it is done, and Aria only finds out on coming back.
      player.handleInterruption(_beginUnknown);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(player.isPlaying, isFalse);
      expect(starter.calls, before);

      activator.granted = false; // the call is still holding the focus
      player.resumeAfterInterruption();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        player.isPlaying,
        isFalse,
        reason: 'a refused focus must not play',
      );

      activator.granted = true; // the call ended
      player.resumeAfterInterruption();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(player.isPlaying, isTrue);
      expect(starter.calls, before + 1);
    },
  );

  test('a user pause during an interruption cancels the resume', () async {
    await startPlaying();
    final before = starter.calls;

    player.handleInterruption(_beginPause);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(player.isPlaying, isFalse);

    // The listener picks the music back up and then stops it for good.
    await player.toggle();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(player.isPlaying, isTrue);
    await player.toggle();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(player.isPlaying, isFalse);

    player.handleInterruption(_endPause);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(player.isPlaying, isFalse, reason: 'a user pause must win');
    expect(starter.calls, before + 1, reason: 'only the manual resume ran');
  });

  test(
    'an interruption while already paused does not start playback',
    () async {
      await player.playSong(list[1], queue: list);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await audio.pause();
      final before = starter.calls;

      player.handleInterruption(_beginPause);
      player.handleInterruption(_endPause);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(player.isPlaying, isFalse);
      expect(starter.calls, before);
    },
  );

  test('the end of an interruption with no start does nothing', () async {
    await startPlaying();
    final before = starter.calls;

    player.handleInterruption(_endPause);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(player.isPlaying, isTrue);
    expect(starter.calls, before, reason: 'spurious ends must be ignored');
  });

  test('a duck never pauses and never resumes', () async {
    await startPlaying();
    final before = starter.calls;

    player.handleInterruption(_beginDuck);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(player.isPlaying, isTrue, reason: 'a duck only lowers the volume');

    player.handleInterruption(_endDuck);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(player.isPlaying, isTrue);
    expect(starter.calls, before);
  });

  test('track that ends during an interruption is not restarted', () async {
    await startPlaying();
    player.handleInterruption(_beginPause);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // The queue runs out while the call is still going.
    final fake = platform.players.values.single;
    fake.currentIndex = fake.children.length - 1;
    fake.emitCompleted();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    final before = starter.calls;

    player.handleInterruption(_endPause);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(player.isPlaying, isFalse);
    expect(
      starter.calls,
      before,
      reason: 'a finished queue must stay finished',
    );
  });
}
