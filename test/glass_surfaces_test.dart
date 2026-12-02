import 'package:aria/models/song.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:aria/ui/widgets/aria_tab_bar.dart';
import 'package:aria/ui/widgets/mini_player.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('mini-player and tab bar use translucent blurred glass', (
    tester,
  ) async {
    final player = PlayerController(
      api: YtMusicApi(
        client: MockClient((_) async => http.Response('{}', 200)),
      ),
    );
    addTearDown(player.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<PlayerController>.value(
        value: player,
        child: CupertinoApp(
          home: CupertinoPageScaffold(
            child: Column(
              children: [
                MiniPlayer(onOpen: () {}),
                AriaTabBar(currentIndex: 0, onSelect: (_) {}),
              ],
            ),
          ),
        ),
      ),
    );
    await player.playSong(
      const Song(
        id: 'song',
        title: 'Glass Song',
        artist: 'Glass Artist',
        album: 'Album',
        imageUrl: '',
        duration: Duration(minutes: 3),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(BackdropFilter), findsNWidgets(2));
    expect(
      find.byWidgetPredicate((widget) {
        if (widget is! Container || widget.decoration is! BoxDecoration) {
          return false;
        }
        final decoration = widget.decoration! as BoxDecoration;
        return decoration.border != null &&
            decoration.color != null &&
            (decoration.color!.toARGB32() >> 24) < 230;
      }),
      findsNWidgets(2),
    );
  });
}
