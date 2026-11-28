import 'package:aria/models/song.dart';
import 'package:aria/services/app_settings.dart';
import 'package:aria/services/library_store.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:aria/ui/screens/now_playing.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('swipeAxisFor', () {
    test('ignores movement under the slop threshold', () {
      expect(swipeAxisFor(const Offset(8, 8)), isNull);
      expect(swipeAxisFor(const Offset(0, 0)), isNull);
    });

    test('reads a downward drag as vertical', () {
      expect(swipeAxisFor(const Offset(4, 60)), Axis.vertical);
      expect(swipeAxisFor(const Offset(0, 200)), Axis.vertical);
    });

    test('reads a sideways drag as horizontal', () {
      expect(swipeAxisFor(const Offset(-120, 8)), Axis.horizontal);
      expect(swipeAxisFor(const Offset(90, -30)), Axis.horizontal);
    });

    test('locks a diagonal drag to its dominant axis', () {
      expect(swipeAxisFor(const Offset(40, 41)), Axis.vertical);
      expect(swipeAxisFor(const Offset(41, 40)), Axis.horizontal);
    });
  });

  group('skipFor', () {
    test('a fast flick left is next', () {
      expect(skipFor(-900), SwipeSkip.next);
    });

    test('a fast flick right is previous', () {
      expect(skipFor(900), SwipeSkip.previous);
    });

    test('slow drags do not skip', () {
      expect(skipFor(-120), SwipeSkip.none);
      expect(skipFor(120), SwipeSkip.none);
      expect(skipFor(0), SwipeSkip.none);
    });

    test('the threshold is exclusive', () {
      expect(skipFor(-300), SwipeSkip.none);
      expect(skipFor(-301), SwipeSkip.next);
      expect(skipFor(301), SwipeSkip.previous);
    });
  });

  group('skipForDrag', () {
    test('a long slow swipe skips once past the fraction', () {
      expect(skipForDrag(-120, width: 400), SwipeSkip.next);
      expect(skipForDrag(120, width: 400), SwipeSkip.previous);
    });

    test('a short drag does not skip', () {
      expect(skipForDrag(-80, width: 400), SwipeSkip.none);
      expect(skipForDrag(80, width: 400), SwipeSkip.none);
    });

    test('an unknown width never skips', () {
      expect(skipForDrag(-400, width: 0), SwipeSkip.none);
    });
  });

  group('resolveSkip', () {
    test('a flick wins even when the travel was short', () {
      expect(
        resolveSkip(velocity: -900, distance: -10, width: 400),
        SwipeSkip.next,
      );
    });

    test('a slow long swipe still skips', () {
      expect(
        resolveSkip(velocity: -40, distance: -160, width: 400),
        SwipeSkip.next,
      );
    });

    test('a small slow drag does nothing', () {
      expect(
        resolveSkip(velocity: -40, distance: -20, width: 400),
        SwipeSkip.none,
      );
    });
  });

  group('dismiss gesture', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('a downward swipe minimises without skipping the song', (
      tester,
    ) async {
      final songs = [
        for (var i = 0; i < 3; i++)
          Song(
            id: '$i',
            title: 'Song $i',
            artist: 'Artist',
            album: 'Album',
            imageUrl: '',
            duration: const Duration(seconds: 180),
          ),
      ];
      final player = PlayerController(
        api: YtMusicApi(
          client: MockClient((_) async => http.Response('{}', 200)),
        ),
      );
      addTearDown(player.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<PlayerController>.value(value: player),
            ChangeNotifierProvider<LibraryStore>(
              create: (_) => LibraryStore(),
            ),
            ChangeNotifierProvider<AppSettings>(create: (_) => AppSettings()),
          ],
          child: const CupertinoApp(home: NowPlayingScreen()),
        ),
      );
      await player.playSong(songs.first, queue: songs);
      await tester.pumpAndSettle();
      expect(player.current?.id, '0');

      // A mostly-vertical drag with enough horizontal movement to win the
      // horizontal arena: the dismiss must consume it, not resolve a skip.
      final centre = tester.getCenter(find.byType(NowPlayingScreen));
      final start = centre - const Offset(0, 40);
      final gesture = await tester.startGesture(start);
      await gesture.moveBy(const Offset(24, 60));
      await tester.pump();
      await gesture.moveBy(const Offset(6, 60));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      expect(player.current?.id, '0');
    });

    testWidgets('a downward swipe on a scrolled page does not skip the song', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 480);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final songs = [
        for (var i = 0; i < 3; i++)
          Song(
            id: '$i',
            title: 'Song $i',
            artist: 'Artist',
            album: 'Album',
            imageUrl: '',
            duration: const Duration(seconds: 180),
          ),
      ];
      final player = PlayerController(
        api: YtMusicApi(
          client: MockClient((_) async => http.Response('{}', 200)),
        ),
      );
      addTearDown(player.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<PlayerController>.value(value: player),
            ChangeNotifierProvider<LibraryStore>(create: (_) => LibraryStore()),
            ChangeNotifierProvider<AppSettings>(create: (_) => AppSettings()),
          ],
          child: const CupertinoApp(home: NowPlayingScreen()),
        ),
      );
      await player.playSong(songs.first, queue: songs);
      await tester.pumpAndSettle();

      // Scroll the body so the dismiss is not allowed to fire, then confirm
      // the page really is scrolled — otherwise this test proves nothing.
      final scrollable = tester.widget<SingleChildScrollView>(
        find.byType(SingleChildScrollView),
      );
      // Jump directly rather than dragging: a drag from the centre can land on
      // a slider or transport button that wins the gesture arena.
      scrollable.controller!.jumpTo(scrollable.controller!.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(scrollable.controller!.position.pixels, greaterThan(0));

      final centre = tester.getCenter(find.byType(NowPlayingScreen));
      final gesture = await tester.startGesture(centre - const Offset(150, 0));
      // Mostly downward, but far enough sideways that the horizontal
      // recogniser wins the arena and the raw travel alone would clear the
      // skip threshold. Only the learned axis can refuse it.
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(32, 44));
        await tester.pump(const Duration(milliseconds: 16));
      }      await gesture.up();
      await tester.pumpAndSettle();

      expect(player.current?.id, '0');
    });
  });
}
