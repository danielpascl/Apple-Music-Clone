import 'package:aria/models/collection.dart';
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

  Future<Collection> seedAlbum() async {
    final album = await store.createAlbum('Mix', first: _song('a'));
    await store.addToAlbum(album.id, _song('b'));
    await store.addToAlbum(album.id, _song('c'));
    return store.albumById(album.id)!;
  }

  group('reorderAlbumSong', () {
    test('moves a song down and persists it', () async {
      final album = await seedAlbum();
      // ReorderableList reports the slot *before* removal, so moving the first
      // song to the end arrives as newIndex == 3.
      final moved = await store.reorderAlbumSong(album.id, 0, 3);
      expect(moved, isTrue);
      expect(store.albumById(album.id)!.songs.map((s) => s.id), [
        'b',
        'c',
        'a',
      ]);

      final reloaded = LibraryStore();
      await reloaded.load();
      expect(reloaded.albumById(album.id)!.songs.map((s) => s.id), [
        'b',
        'c',
        'a',
      ]);
    });

    test('moves a song up', () async {
      final album = await seedAlbum();
      expect(await store.reorderAlbumSong(album.id, 2, 0), isTrue);
      expect(store.albumById(album.id)!.songs.map((s) => s.id), [
        'c',
        'a',
        'b',
      ]);
    });

    test('a no-op move changes nothing', () async {
      final album = await seedAlbum();
      expect(await store.reorderAlbumSong(album.id, 1, 1), isFalse);
      expect(store.albumById(album.id)!.songs.map((s) => s.id), [
        'a',
        'b',
        'c',
      ]);
    });

    test('out-of-range indices are ignored', () async {
      final album = await seedAlbum();
      expect(await store.reorderAlbumSong(album.id, 5, 0), isFalse);
      expect(await store.reorderAlbumSong('user:missing', 0, 1), isFalse);
    });

    test('keeps the song count in step', () async {
      final album = await seedAlbum();
      await store.reorderAlbumSong(album.id, 0, 2);
      expect(store.albumById(album.id)!.songCount, 3);
    });
  });

  group('reorderAlbum', () {
    test('moves a whole album in the shelf', () async {
      final first = await store.createAlbum('First');
      final second = await store.createAlbum('Second');
      expect(store.albums.map((a) => a.id), [second.id, first.id]);

      expect(await store.reorderAlbum(0, 2), isTrue);
      expect(store.albums.map((a) => a.id), [first.id, second.id]);
    });

    test('a no-op move returns false', () async {
      await store.createAlbum('Only');
      expect(await store.reorderAlbum(0, 0), isFalse);
    });
  });
}
