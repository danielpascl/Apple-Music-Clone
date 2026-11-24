import 'package:aria/services/lyrics_share.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LyricsShareSelection', () {
    test('starts empty when no line is given', () {
      final selection = LyricsShareSelection();
      expect(selection.isEmpty, isTrue);
      expect(selection.count, 0);
      expect(selection.first, isNull);
      expect(selection.linesOf(const ['a', 'b']), isEmpty);
    });

    test('a first tap picks exactly one line', () {
      final selection = LyricsShareSelection()..toggle(4);
      expect(selection.first, 4);
      expect(selection.last, 4);
      expect(selection.count, 1);
      expect(selection.contains(4), isTrue);
      expect(selection.contains(3), isFalse);
    });

    test('an initial index starts selected', () {
      final selection = LyricsShareSelection(initial: 7);
      expect(selection.count, 1);
      expect(selection.contains(7), isTrue);
    });

    test('tapping the only picked line again clears the card', () {
      final selection = LyricsShareSelection()..toggle(2);
      selection.toggle(2);
      expect(selection.isEmpty, isTrue);
    });

    test('tapping an end shrinks the pick from that end', () {
      final selection = LyricsShareSelection(initial: 3);
      selection.toggle(4);
      selection.toggle(5);
      expect(selection.count, 3);

      selection.toggle(5);
      expect(selection.count, 2);
      expect(selection.last, 4);

      selection.toggle(3);
      expect(selection.count, 1);
      expect(selection.first, 4);
    });

    test('tapping inside a pick restarts from that line', () {
      final selection = LyricsShareSelection(initial: 5);
      selection.toggle(6);
      selection.toggle(7);

      selection.toggle(6);
      expect(selection.first, 6);
      expect(selection.last, 6);
    });

    test('an adjacent tap extends the pick', () {
      final selection = LyricsShareSelection(initial: 2);
      selection.toggle(3);
      expect(selection.first, 2);
      expect(selection.last, 3);

      selection.toggle(1);
      expect(selection.first, 1);
      expect(selection.last, 3);
    });

    test('a fourth adjacent tap reports the limit and changes nothing', () {
      final selection = LyricsShareSelection(initial: 10);
      selection.toggle(11);
      selection.toggle(12);
      expect(selection.count, LyricsShareSelection.maxLines);

      var limits = 0;
      selection.toggle(13, onLimitReached: () => limits++);
      expect(limits, 1);
      expect(selection.first, 10);
      expect(selection.last, 12);

      selection.toggle(9, onLimitReached: () => limits++);
      expect(limits, 2);
      expect(selection.count, LyricsShareSelection.maxLines);
    });

    test('a distant tap starts a new pick of one line', () {
      final selection = LyricsShareSelection(initial: 1);
      selection.toggle(2);
      selection.toggle(3);
      expect(selection.count, 3);

      selection.toggle(9);
      expect(selection.first, 9);
      expect(selection.last, 9);
    });

    test('blank separator lines are dropped but keep their index', () {
      final selection = LyricsShareSelection(initial: 0);
      selection.toggle(1);
      selection.toggle(2);

      expect(selection.linesOf(const ['one', '  ', 'three', 'four']), const [
        'one',
        'three',
      ]);
    });

    test('an initial index outside the lines yields nothing to draw', () {
      final selection = LyricsShareSelection(initial: 40);
      expect(selection.linesOf(const ['a', 'b']), isEmpty);
    });
  });
}
