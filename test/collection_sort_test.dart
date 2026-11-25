import 'package:aria/models/song.dart';
import 'package:aria/services/collection_sort.dart';
import 'package:flutter_test/flutter_test.dart';

Song _song(
  String id, {
  String? title,
  String artist = 'Artist',
  String album = 'Album',
  int seconds = 180,
  String year = '',
}) => Song(
  id: id,
  title: title ?? id,
  artist: artist,
  album: album,
  imageUrl: '',
  duration: Duration(seconds: seconds),
  year: year,
);

void main() {
  group('TrackSort', () {
    test('custom is the saved order and hides the direction', () {
      expect(TrackSort.custom.isCustom, isTrue);
      expect(TrackSort.custom.label, 'Custom');
      expect(TrackSort.custom.ascending, isTrue);
    });

    test('a field order spells the direction out', () {
      const sort = TrackSort(order: TrackOrder.title, ascending: false);
      expect(sort.isCustom, isFalse);
      expect(sort.label, 'Title · Descending');
    });

    test('select keeps the direction, flip keeps the field', () {
      const sort = TrackSort(order: TrackOrder.artist, ascending: false);
      expect(
        sort.select(TrackOrder.year),
        const TrackSort(order: TrackOrder.year, ascending: false),
      );
      expect(
        sort.flip(),
        const TrackSort(order: TrackOrder.artist, ascending: true),
      );
    });

    test('equality is field plus direction', () {
      const a = TrackSort(order: TrackOrder.album);
      const b = TrackSort(order: TrackOrder.album);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(
        a,
        isNot(const TrackSort(order: TrackOrder.album, ascending: false)),
      );
    });
  });

  group('sortSongs', () {
    final songs = [
      _song(
        'c',
        title: 'Cherry',
        artist: 'Zed',
        album: 'B',
        seconds: 300,
        year: '1999',
      ),
      _song(
        'a',
        title: 'Apple',
        artist: 'Mia',
        album: 'A',
        seconds: 100,
        year: '2005',
      ),
      _song(
        'b',
        title: 'Banana',
        artist: 'Mia',
        album: 'C',
        seconds: 200,
        year: '',
      ),
    ];

    test('custom returns the saved order untouched', () {
      expect(sortSongs(songs, TrackSort.custom).map((s) => s.id), [
        'c',
        'a',
        'b',
      ]);
    });

    test('custom descending reverses it', () {
      expect(
        sortSongs(songs, const TrackSort(ascending: false)).map((s) => s.id),
        ['b', 'a', 'c'],
      );
    });

    test('sorts by title', () {
      expect(
        sortSongs(
          songs,
          const TrackSort(order: TrackOrder.title),
        ).map((s) => s.title),
        ['Apple', 'Banana', 'Cherry'],
      );
    });

    test('ties keep the saved order', () {
      // Both "Mia" tracks sort by artist equally; Apple was saved after Cherry
      // so it must stay after it.
      final byArtist = sortSongs(
        songs,
        const TrackSort(order: TrackOrder.artist),
      );
      expect(byArtist.map((s) => s.id), ['a', 'b', 'c']);

      final byArtistDesc = sortSongs(
        songs,
        const TrackSort(order: TrackOrder.artist, ascending: false),
      );
      // Reversing a tie-break flips the saved order too, which is what a
      // descending sort should do.
      expect(byArtistDesc.map((s) => s.id), ['c', 'a', 'b']);
    });

    test('sorts by duration and year', () {
      expect(
        sortSongs(
          songs,
          const TrackSort(order: TrackOrder.duration),
        ).map((s) => s.duration.inSeconds),
        [100, 200, 300],
      );
      expect(
        sortSongs(
          songs,
          const TrackSort(order: TrackOrder.year),
        ).map((s) => s.year),
        ['', '1999', '2005'],
      );
    });

    test('a trailing number sorts numerically', () {
      final numbered = [
        _song('t10', title: 'Track 10'),
        _song('t2', title: 'Track 2'),
        _song('t1', title: 'Track 1'),
      ];
      expect(
        sortSongs(
          numbered,
          const TrackSort(order: TrackOrder.title),
        ).map((s) => s.title),
        ['Track 1', 'Track 2', 'Track 10'],
      );
    });

    test('does not mutate the input', () {
      final original = List.of(songs);
      sortSongs(songs, const TrackSort(order: TrackOrder.title));
      expect(songs, original);
    });

    test('handles empty and single-item lists', () {
      expect(sortSongs(const [], TrackSort.custom), isEmpty);
      expect(
        sortSongs([songs.first], const TrackSort(order: TrackOrder.title)),
        [songs.first],
      );
    });
  });

  group('filterSongs', () {
    final songs = [
      _song('a', title: 'Apple', artist: 'Mia', album: 'Red'),
      _song('b', title: 'Banana', artist: 'Zed', album: 'Blue'),
    ];

    test('a blank query is a no-op', () {
      expect(filterSongs(songs, ''), songs);
      expect(filterSongs(songs, '   '), songs);
    });

    test('matches title, artist and album, case-insensitively', () {
      expect(filterSongs(songs, 'app').map((s) => s.id), ['a']);
      expect(filterSongs(songs, 'ZED').map((s) => s.id), ['b']);
      expect(filterSongs(songs, 'red').map((s) => s.id), ['a']);
    });

    test('no match returns empty', () {
      expect(filterSongs(songs, 'nope'), isEmpty);
    });
  });

  group('viewOf', () {
    test('filters first, then sorts', () {
      final songs = [
        _song('1', title: 'Zebra', artist: 'Same'),
        _song('2', title: 'Ant', artist: 'Same'),
        _song('3', title: 'Zulu', artist: 'Other'),
      ];
      final view = viewOf(
        songs,
        sort: const TrackSort(order: TrackOrder.title),
        query: 'same',
      );
      expect(view.map((s) => s.title), ['Ant', 'Zebra']);
    });

    test('defaults to the saved order', () {
      final songs = [_song('1'), _song('2')];
      expect(viewOf(songs), songs);
    });
  });
}
