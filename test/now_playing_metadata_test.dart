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
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('now-playing metadata is left aligned without a glass card', (
    tester,
  ) async {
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
    await player.playSong(
      const Song(
        id: 'song',
        title: 'Fireflies',
        artist: 'Owl City',
        album: 'Ocean Eyes',
        imageUrl: '',
        duration: Duration(minutes: 3, seconds: 48),
      ),
    );
    await tester.pumpAndSettle();

    final title = find.text('Fireflies');
    final artist = find.text('Owl City');
    expect(tester.widget<Text>(title).textAlign, TextAlign.start);
    expect(tester.widget<Text>(artist).textAlign, TextAlign.start);
    expect(
      tester.getTopLeft(title).dx,
      closeTo(tester.getTopLeft(artist).dx, 1),
    );
    expect(
      find.ancestor(of: title, matching: find.byType(BackdropFilter)),
      findsNothing,
    );
    expect(
      find.ancestor(of: artist, matching: find.byType(BackdropFilter)),
      findsNothing,
    );
  });

  testWidgets('a title wider than the player scrolls on one line', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final player = PlayerController(
      api: YtMusicApi(
        client: MockClient((_) async => http.Response('{}', 200)),
      ),
    );
    addTearDown(player.dispose);

    const titleText = 'Just A Stranger (feat. Steve Lacy)';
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
    await player.playSong(
      const Song(
        id: 'long-song',
        title: titleText,
        artist: 'Kali Uchis',
        album: 'Isolation',
        imageUrl: '',
        duration: Duration(minutes: 3),
      ),
    );
    await tester.pump();

    await tester.pump();
    final title = find.text(titleText).first;
    expect(tester.widget<Text>(title).maxLines, 1);
    final startX = tester.getTopLeft(title).dx;
    await tester.pump(const Duration(seconds: 5));
    expect(tester.getTopLeft(title).dx, lessThan(startX - 20));
  });
}
