import 'dart:convert';

import 'package:aria/models/song.dart';
import 'package:aria/services/player_controller.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Song _song(String id, String title) => Song(
  id: id,
  title: title,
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'search mix extends even when radio is empty and the first seeds repeat',
    () async {
      final player = PlayerController(
        api: YtMusicApi(
          client: MockClient((_) async => _json({'error': 'no radio'})),
        ),
      );
      addTearDown(player.dispose);

      final wonderwall = _song('w', 'Wonderwall');
      final champagne = _song('c', 'Champagne Supernova');
      final don = _song('d', 'Don’t Look Back In Anger');
      final some = _song('s', 'Some Might Say');

      // Search rows often contain several near-identical "Champagne Supernova"
      // entries with different ids. The first three seeds can therefore look
      // like a two-song loop while later rows are still playable material.
      await player.playMix(
        wonderwall,
        source: [
          wonderwall,
          champagne,
          _song('c2', 'Champagne Supernova'),
          don,
          some,
        ],
      );

      expect(player.queue.map((s) => s.id), ['w', 'c', 'c2', 'd', 's']);
    },
  );
}
