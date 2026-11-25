import 'package:aria/services/app_settings.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:aria/ui/widgets/playback_options.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _harness(AppSettings settings, PlayerController player) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AppSettings>.value(value: settings),
      ChangeNotifierProvider<PlayerController>.value(value: player),
    ],
    child: CupertinoApp(
      home: CupertinoPageScaffold(
        child: Center(
          child: Builder(
            builder: (context) => CupertinoButton(
              onPressed: () => showPlaybackOptions(context),
              child: const Text('Options'),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late AppSettings settings;
  late PlayerController player;

  setUp(() {
    settings = AppSettings();
    player = PlayerController(
      api: YtMusicApi(
        client: MockClient((_) async => http.Response('{}', 200)),
      ),
    );
  });

  tearDown(() => player.dispose());

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(_harness(settings, player));
    await tester.tap(find.text('Options'));
    await tester.pumpAndSettle();
  }

  testWidgets('picking a speed stores it and lights that pill', (tester) async {
    await open(tester);

    expect(find.text('1x'), findsOneWidget);
    await tester.tap(find.text('1.5x'));
    await tester.pumpAndSettle();

    expect(settings.playbackSpeed, 1.5);
    expect(settings.playbackSpeedLabel, '1.5x');
  });

  testWidgets('crossfade defaults to off and can be set', (tester) async {
    await open(tester);

    expect(settings.crossfadeSeconds, 0);
    expect(settings.crossfadeLabel, 'Off');

    await tester.tap(find.text('6s'));
    await tester.pumpAndSettle();

    expect(settings.crossfadeSeconds, 6);
    expect(settings.crossfade, const Duration(seconds: 6));
    expect(settings.crossfadeLabel, '6s');
  });

  testWidgets('a sleep timer counts down and can be cancelled', (tester) async {
    await open(tester);

    expect(
      find.text('Pauses playback once the timer runs out.'),
      findsOneWidget,
    );

    await tester.tap(find.text('15 min'));
    // Not pumpAndSettle: the countdown ticks every second and would keep
    // rescheduling frames forever.
    await tester.pump(const Duration(milliseconds: 200));

    expect(player.sleepArmed, isTrue);
    expect(player.sleepRemaining, const Duration(minutes: 15));
    expect(find.text('Stopping in 15:00.'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 200));

    expect(player.sleepArmed, isFalse);
    expect(
      find.text('Pauses playback once the timer runs out.'),
      findsOneWidget,
    );
  });

  testWidgets('video is off by default and hides the subtitle switch', (
    tester,
  ) async {
    await open(tester);

    expect(settings.videoEnabled, isFalse);
    expect(find.text('VIDEO'), findsOneWidget);
    expect(find.text('SUBTITLES'), findsNothing);
    expect(
      find.text('Shows the cover art while the music plays.'),
      findsOneWidget,
    );

    await tester.tap(find.text('On'));
    await tester.pumpAndSettle();

    expect(settings.videoEnabled, isTrue);
    expect(find.text('SUBTITLES'), findsOneWidget);
    expect(
      find.text(
        'Plays the music video in the artwork slot. '
        'Uses much more data.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('subtitles default on and can be turned off', (tester) async {
    await settings.setVideoEnabled(true);
    await open(tester);

    expect(settings.subtitlesEnabled, isTrue);
    // Video's own "On" plus the subtitle one.
    expect(find.text('On'), findsNWidgets(2));

    // Three "Off" pills exist (video, subtitles, crossfade); the subtitle one
    // is the middle of them in tree order.
    await tester.tap(find.text('Off').at(1));
    await tester.pumpAndSettle();

    expect(settings.subtitlesEnabled, isFalse);
  });

  testWidgets('stopping at the end of the track is offered too', (
    tester,
  ) async {
    await open(tester);

    await tester.tap(find.text('End of track'));
    await tester.pumpAndSettle();

    expect(player.sleepAtTrackEnd, isTrue);
    expect(player.sleepArmed, isTrue);
    expect(find.text('Stopping after this track.'), findsOneWidget);

    player.cancelSleepTimer();
    await tester.pumpAndSettle();
    expect(player.sleepArmed, isFalse);
  });
}
