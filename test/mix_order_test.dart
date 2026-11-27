import 'package:aria/models/song.dart';
import 'package:aria/services/player_controller.dart';
import 'package:flutter_test/flutter_test.dart';

Song _song(String id) => Song(
  id: id,
  title: 'Song $id',
  artist: 'Artist',
  album: 'Album',
  imageUrl: '',
  duration: const Duration(seconds: 180),
);

void main() {
  final list = [
    _song('a'),
    _song('b'),
    _song('c'),
    _song('d'),
    _song('e'),
    _song('f'),
  ];

  group('mixSeeds', () {
    test('takes the tapped row and the two below it', () {
      expect(mixSeeds(list[1], list).map((s) => s.id), ['b', 'c', 'd']);
    });

    test('never rewinds to rows above the tapped one', () {
      // The listener picked row 4, so the mix starts there instead of at row 1.
      expect(mixSeeds(list[3], list).map((s) => s.id), ['d', 'e', 'f']);
    });

    test('a short tail yields a short run', () {
      expect(mixSeeds(list.last, list).map((s) => s.id), ['f']);
    });

    test('a song missing from the list stands alone', () {
      expect(mixSeeds(_song('zz'), list).map((s) => s.id), ['zz']);
    });

    test('the successor count is configurable', () {
      expect(
        mixSeeds(list.first, list, successors: 0).map((s) => s.id),
        ['a'],
      );
      expect(
        mixSeeds(list.first, list, successors: 4).map((s) => s.id),
        ['a', 'b', 'c', 'd', 'e'],
      );
    });
  });

  group('mergeMix', () {
    test('seeds stay first and fill follows', () {
      final seeds = [_song('a'), _song('b')];
      final fill = [_song('c'), _song('d')];

      expect(mergeMix(seeds, fill).map((s) => s.id), ['a', 'b', 'c', 'd']);
    });

    test('repeats of a seed are dropped from the fill', () {
      final seeds = [_song('a'), _song('b')];
      final fill = [_song('b'), _song('c'), _song('a'), _song('d')];

      expect(mergeMix(seeds, fill).map((s) => s.id), ['a', 'b', 'c', 'd']);
    });

    test('the result is capped', () {
      final seeds = [_song('a')];
      final fill = [for (var i = 0; i < 80; i++) _song('f$i')];

      expect(mergeMix(seeds, fill), hasLength(50));
      expect(mergeMix(seeds, fill).first.id, 'a');
    });

    test('an empty fill leaves the seeds untouched', () {
      final seeds = [_song('a'), _song('b')];
      expect(mergeMix(seeds, const []).map((s) => s.id), ['a', 'b']);
    });
  });
}
