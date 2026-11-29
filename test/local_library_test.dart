import 'package:aria/models/song.dart';
import 'package:aria/services/local_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _song(
  String id, {
  String title = 'Track',
  String artist = 'Aria',
  String album = 'First Light',
  String image = '',
}) => Song(
  id: id,
  title: '$title $id',
  artist: artist,
  album: album,
  imageUrl: image,
  duration: const Duration(minutes: 3),
  year: '2021',
  albumId: LocalLibrary.albumIdFor(artist, album),
);

LocalTrack _track(Song song, {String? path, int at = 0}) =>
    LocalTrack(song: song, path: path ?? '/music/${song.id}.mp3', addedAt: at);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('ids', () {
    test('fnv1a is stable and 64-bit', () {
      expect(fnv1a('Aria'), fnv1a('Aria'));
      expect(fnv1a('Aria'), isNot(fnv1a('aria')));
      expect(fnv1a(''), 0xcbf29ce484222325);
      expect(fnv1a('anything') & 0xFFFFFFFF00000000, isNot(0));
    });

    test('album ids group by artist and album, ignoring case', () {
      expect(
        LocalLibrary.albumIdFor('Billie Eilish', 'Happier Than Ever'),
        LocalLibrary.albumIdFor('billie eilish', 'HAPPIER THAN EVER'),
      );
      expect(
        LocalLibrary.albumIdFor('A', 'One'),
        isNot(LocalLibrary.albumIdFor('A', 'Two')),
      );
      expect(LocalLibrary.albumIdFor('A', 'One'), startsWith('local:album:'));
    });
  });

  group('grouping', () {
    test('an empty library has no collections', () async {
      final library = LocalLibrary();
      await library.load();

      expect(library.isEmpty, isTrue);
      expect(library.count, 0);
      expect(library.collections, isEmpty);
      expect(library.collectionById(LocalLibrary.filesId), isNull);
      library.dispose();
    });

    test('files is one flat list while albums split by tags', () async {
      final library = LocalLibrary();
      await library.load();
      final one = _song('a', title: 'One');
      final two = _song('b', title: 'Two');
      final other = _song('c', album: 'Second Wind', artist: 'Kite');

      await library.addAll([
        _track(one, at: 1),
        _track(two, at: 2),
        _track(other, at: 3),
      ]);

      expect(library.count, 3);
      expect(library.files.songs.map((s) => s.id), ['a', 'b', 'c']);
      expect(library.files.songCount, 3);

      final albums = library.collections;
      expect(albums, hasLength(2));
      expect(albums.first.title, 'First Light');
      expect(albums.first.subtitle, 'Aria');
      expect(albums.first.songs.map((s) => s.id), ['a', 'b']);
      expect(albums.last.title, 'Second Wind');
      expect(library.collectionById(albums.last.id)?.songs.single.id, 'c');
      library.dispose();
    });

    test('missing tags fall back to readable placeholders', () async {
      final library = LocalLibrary();
      await library.load();
      await library.addAll([
        _track(
          const Song(
            id: 'x',
            title: 'Untitled',
            artist: '',
            album: '',
            imageUrl: '',
            duration: Duration.zero,
          ),
        ),
      ]);

      final album = library.collections.single;
      expect(album.title, 'Unknown Album');
      expect(album.subtitle, 'Unknown Artist');
      library.dispose();
    });

    test('the cover is the first track that has one', () async {
      final library = LocalLibrary();
      await library.load();
      await library.addAll([
        _track(_song('a'), at: 1),
        _track(_song('b', image: 'file:///art/b.jpg'), at: 2),
      ]);

      expect(library.collections.single.imageUrl, 'file:///art/b.jpg');
      expect(library.files.imageUrl, '');
      library.dispose();
    });
  });

  group('lookups', () {
    test('pathOf resolves only imported songs', () async {
      final library = LocalLibrary();
      await library.load();
      final song = _song('a');
      await library.addAll([_track(song, path: '/music/a.flac')]);

      expect(library.contains('a'), isTrue);
      expect(library.pathOf(song), '/music/a.flac');
      expect(library.pathOfId('a'), '/music/a.flac');
      expect(library.pathOf(_song('nope')), isNull);
      library.dispose();
    });
  });

  group('mutations', () {
    test('re-importing a file refreshes it instead of duplicating', () async {
      final library = LocalLibrary();
      await library.load();
      await library.addAll([_track(_song('a', title: 'Old'), at: 1)]);
      final added = await library.addAll([
        _track(_song('a', title: 'New'), at: 5),
      ]);

      expect(added, 0);
      expect(library.count, 1);
      expect(library.songs.single.title, 'New a');
      expect(library.pathOfId('a'), '/music/a.mp3');
      library.dispose();
    });

    test('tracks stay in import order', () async {
      final library = LocalLibrary();
      await library.load();
      await library.addAll([
        _track(_song('late'), at: 30),
        _track(_song('early'), at: 10),
        _track(_song('middle'), at: 20),
      ]);

      expect(library.songs.map((s) => s.id), ['early', 'middle', 'late']);
      library.dispose();
    });

    test('removeSongs and removeCollection only drop the rows', () async {
      final library = LocalLibrary();
      await library.load();
      await library.addAll([
        _track(_song('a'), at: 1),
        _track(_song('b'), at: 2),
        _track(_song('c', album: 'Other'), at: 3),
      ]);

      await library.removeSongs(['a']);
      expect(library.songs.map((s) => s.id), ['b', 'c']);

      final album = library.collections.firstWhere((c) => c.songs.length == 1);
      await library.removeCollection(album.id);
      expect(library.count, 1);

      await library.removeCollection(LocalLibrary.filesId);
      expect(library.isEmpty, isTrue);
      library.dispose();
    });

    test('reorder only reshuffles the slots it was given', () async {
      final library = LocalLibrary();
      await library.load();
      await library.addAll([
        _track(_song('a', album: 'One'), at: 1),
        _track(_song('x', album: 'Two'), at: 2),
        _track(_song('b', album: 'One'), at: 3),
      ]);
      expect(library.songs.map((s) => s.id), ['a', 'x', 'b']);

      final saved = await library.reorder(['b', 'a']);

      expect(saved, isTrue);
      // The "Two" row keeps slot 1; the album's own order flips around it.
      expect(library.songs.map((s) => s.id), ['b', 'x', 'a']);
      library.dispose();
    });

    test(
      'reorder refuses a list that is not a subset of the library',
      () async {
        final library = LocalLibrary();
        await library.load();
        await library.addAll([_track(_song('a'))]);

        expect(await library.reorder(['a', 'ghost']), isFalse);
        expect(await library.reorder(['a']), isFalse);
        expect(library.songs.map((s) => s.id), ['a']);
        library.dispose();
      },
    );
  });

  group('persistence', () {
    test('a saved library comes back intact', () async {
      final first = LocalLibrary();
      await first.load();
      await first.addAll([
        _track(_song('a', image: 'file:///art/a.jpg'), at: 7),
        _track(_song('b', album: 'Other'), at: 8),
      ]);
      first.dispose();

      final second = LocalLibrary();
      await second.load();

      expect(second.isReady, isTrue);
      expect(second.songs.map((s) => s.id), ['a', 'b']);
      expect(second.pathOfId('a'), '/music/a.mp3');
      expect(second.songs.first.imageUrl, 'file:///art/a.jpg');
      expect(second.songs.first.year, '2021');
      expect(second.collections.first.title, 'First Light');
      second.dispose();
    });

    test('a custom order survives a restart', () async {
      final first = LocalLibrary();
      await first.load();
      await first.addAll([
        _track(_song('a'), at: 1),
        _track(_song('b'), at: 2),
      ]);
      await first.reorder(['b', 'a']);
      first.dispose();

      final second = LocalLibrary();
      await second.load();
      expect(second.songs.map((s) => s.id), ['b', 'a']);
      second.dispose();
    });

    test('garbage in storage degrades to an empty library', () async {
      SharedPreferences.setMockInitialValues({
        LocalLibrary.storageKey: 'not json at all',
      });
      final library = LocalLibrary();
      await library.load();

      expect(library.isEmpty, isTrue);
      expect(library.isReady, isTrue);
      library.dispose();
    });

    test('rows without a usable path are dropped, not fatal', () async {
      SharedPreferences.setMockInitialValues({
        LocalLibrary.storageKey:
            '{"version":1,"items":[{"song":{"id":"a","title":"A"},'
            '"path":""},{"song":{"id":"b","title":"B","duration":10},'
            '"path":"/music/b.mp3","at":4}]}',
      });
      final library = LocalLibrary();
      await library.load();

      expect(library.songs.map((s) => s.id), ['b']);
      library.dispose();
    });
  });
}
