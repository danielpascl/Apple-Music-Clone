import 'package:aria/services/player_controller.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  // Constructing a real AudioPlayer touches a method channel, so the binding
  // has to exist even in a plain (non-widget) test.
  TestWidgetsFlutterBinding.ensureInitialized();

  late PlayerController player;

  setUp(() {
    player = PlayerController(
      api: YtMusicApi(
        client: MockClient((_) async => http.Response('{}', 200)),
      ),
    );
  });

  tearDown(() => player.dispose());

  test('nothing is armed by default', () {
    expect(player.sleepArmed, isFalse);
    expect(player.sleepRemaining, isNull);
    expect(player.sleepAtTrackEnd, isFalse);
  });

  test('a timer arms a countdown immediately', () {
    player.startSleepTimer(const Duration(minutes: 30));

    expect(player.sleepArmed, isTrue);
    expect(player.sleepRemaining, const Duration(minutes: 30));
    expect(player.sleepEndsAt, isNotNull);
    expect(player.sleepAtTrackEnd, isFalse);
  });

  test('cancelling clears every trace of the timer', () {
    player.startSleepTimer(const Duration(minutes: 30));
    player.cancelSleepTimer();

    expect(player.sleepArmed, isFalse);
    expect(player.sleepRemaining, isNull);
    expect(player.sleepEndsAt, isNull);
  });

  test('stopping at the end of the track replaces a running timer', () {
    player.startSleepTimer(const Duration(minutes: 30));
    player.sleepAfterTrack();

    expect(player.sleepAtTrackEnd, isTrue);
    expect(player.sleepArmed, isTrue);
    // A wall-clock countdown and an end-of-track stop are alternatives, not
    // companions: keeping both would leave two things racing to pause.
    expect(player.sleepRemaining, isNull);
  });

  test('the countdown ticks down without going negative', () async {
    player.startSleepTimer(const Duration(seconds: 2));
    expect(player.sleepRemaining, const Duration(seconds: 2));

    await Future<void>.delayed(const Duration(milliseconds: 1100));
    expect(player.sleepRemaining!.inMilliseconds, lessThan(2000));

    player.cancelSleepTimer();
  });

  test('speed and crossfade are clamped on the way in', () async {
    await player.setSpeed(0.1);
    expect(player.playbackSpeed, 0.5);

    await player.setSpeed(9);
    expect(player.playbackSpeed, 2.0);

    await player.setCrossfade(const Duration(seconds: -4));
    expect(player.crossfade, Duration.zero);

    await player.setCrossfade(const Duration(seconds: 6));
    expect(player.crossfade, const Duration(seconds: 6));
  });

  test('gain is a plain multiplier until a fade moves it', () {
    expect(player.volume, 1);
    expect(player.gain, 1);
    expect(player.effectiveVolume, 1);
  });
}
