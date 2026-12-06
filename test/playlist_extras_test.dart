import 'package:aria/models/song.dart';
import 'package:aria/services/library_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _song(String id) => Song(
  id: id,
  title: id,
  artist: 'Artist',
  album: 'Album',
  imageUrl: '',
  duration: const Duration(seconds: 100),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late LibraryStore store;

  setUp(() async {
    store = LibraryStore();
    await store.load();
  });

  group('playlist extras', () {
    test('adds a song to the overlay of one playlist only', () async {
      final added = await store.addToPlaylist('VLPLone', _song('x'));

      expect(added, isTrue);
      expect(store.extraSongsFor('VLPLone').map((s) => s.id), ['x']);
      expect(store.extraSongsFor('VLPLtwo'), isEmpty);
      expect(store.hasExtraSong('VLPLone', _song('x')), isTrue);
      expect(store.hasExtraSong('VLPLtwo', _song('x')), isFalse);
    });

    test('ignores a song that is already in the overlay', () async {
      await store.addToPlaylist('VLPLone', _song('x'));

      final again = await store.addToPlaylist('VLPLone', _song('x'));

      expect(again, isFalse);
      expect(store.extraSongsFor('VLPLone').length, 1);
    });

    test('survives a reload', () async {
      await store.addToPlaylist('VLPLone', _song('x'));
      await store.addToPlaylist('VLPLone', _song('y'));

      final reopened = LibraryStore();
      await reopened.load();

      expect(reopened.extraSongsFor('VLPLone').map((s) => s.id), ['y', 'x']);
    });

    test('removes a song and drops the key when it empties', () async {
      await store.addToPlaylist('VLPLone', _song('x'));
      await store.addToPlaylist('VLPLone', _song('y'));

      await store.removeFromPlaylist('VLPLone', _song('y'));

      expect(store.extraSongsFor('VLPLone').map((s) => s.id), ['x']);

      await store.removeFromPlaylist('VLPLone', _song('x'));

      expect(store.extraSongsFor('VLPLone'), isEmpty);
      final reopened = LibraryStore();
      await reopened.load();
      expect(reopened.extraSongsFor('VLPLone'), isEmpty);
    });

    test('removing an unknown song leaves the overlay alone', () async {
      await store.addToPlaylist('VLPLone', _song('x'));

      await store.removeFromPlaylist('VLPLone', _song('nope'));

      expect(store.extraSongsFor('VLPLone').map((s) => s.id), ['x']);
    });
  });
}
