import 'package:aria/models/lyrics.dart';
import 'package:aria/services/lrc.dart';
import 'package:flutter_test/flutter_test.dart';

Duration ms(int value) => Duration(milliseconds: value);

List<LyricLine> parse(String raw, {Duration? duration}) =>
    Lrc.parse(raw, duration: duration);

void main() {
  group('LRC timestamps', () {
    test('reads centiseconds, milliseconds and bare seconds', () {
      final lines = parse(
        '[00:09.76]a\n[00:12.5]b\n[00:20.123]c\n[01:02]d',
      );
      expect(lines.map((l) => l.start).toList(), [
        ms(9760),
        ms(12500),
        ms(20123),
        ms(62000),
      ]);
    });

    test('closes each line at the start of the next', () {
      final lines = parse('[00:01.00]a\n[00:03.50]b');
      expect(lines.first.end, ms(3500));
      expect(lines.first.start, ms(1000));
    });

    test('uses the track length to close the final line', () {
      final lines = parse('[00:01.00]only', duration: ms(40000));
      expect(lines.single.end, ms(40000));
    });

    test('gives the last line a default span without a duration', () {
      final lines = parse('[00:01.00]only');
      expect(lines.single.end, ms(5000));
    });

    test('applies the offset tag in both directions', () {
      expect(parse('[offset:+500]\n[00:10.00]a').single.start, ms(10500));
      expect(parse('[offset:-500]\n[00:10.00]a').single.start, ms(9500));
    });

    test('ignores metadata tags and untimed prose', () {
      final lines = parse(
        '[ti:Title]\n[ar:Artist]\nplain prose\n[00:05.00]words',
      );
      expect(lines.single.text, 'words');
    });

    test('expands a chorus written under several timestamps', () {
      final lines = parse('[00:10.00][00:30.00][00:50.00]chorus');
      expect(lines.length, 3);
      expect(lines.every((l) => l.text == 'chorus'), isTrue);
      expect(lines.map((l) => l.start.inMilliseconds), [10000, 30000, 50000]);
    });

    test('keeps the output ordered even when the file is not', () {
      final lines = parse('[00:30.00]late\n[00:10.00]early');
      expect(lines.map((l) => l.text), ['early', 'late']);
    });

    test('looksTimed only fires on real timestamps', () {
      expect(Lrc.looksTimed('[00:01.00]a'), isTrue);
      expect(Lrc.looksTimed('just words'), isFalse);
      expect(Lrc.looksTimed('[ti:Hello]'), isFalse);
    });

    test('returns nothing for empty input', () {
      expect(parse(''), isEmpty);
      expect(parse('   \n  '), isEmpty);
    });
  });

  group('enhanced LRC word timings', () {
    test('gives every word its own span', () {
      final lines = parse(
        '[00:10.00]<00:10.00>Hold <00:10.50>my <00:10.90>hand',
      );
      final words = lines.single.words;
      expect(words.map((w) => w.text.trim()), ['Hold', 'my', 'hand']);
      expect(words[0].start, ms(10000));
      expect(words[1].start, ms(10500));
      // The final word inherits the line's end.
      expect(words.last.end, lines.single.end);
    });

    test('strips the word tags out of the display text', () {
      final lines = parse('[00:10.00]<00:10.00>Hold <00:10.50>on');
      expect(lines.single.text, 'Hold on');
      expect(lines.single.hasWordSync, isTrue);
    });

    test('a single tag is not word sync, it is just noise', () {
      final lines = parse('[00:10.00]<00:10.00>whole line');
      expect(lines.single.words, isEmpty);
      expect(lines.single.text, 'whole line');
    });

    test('clamps a backwards word timing instead of flickering', () {
      final lines = parse(
        '[00:10.00]<00:10.00>a <00:09.00>b',
      );
      final words = lines.single.words;
      expect(words[1].end, greaterThan(words[1].start));
    });
  });

  group('highlighting', () {
    final lines = parse('[00:00.00]one\n[00:10.00]two\n[00:20.00]three');

    test('reports -1 before the first line starts', () {
      expect(Lrc.activeIndex(parse('[00:05.00]a'), Duration.zero), -1);
      expect(Lrc.activeIndex(const [], Duration.zero), -1);
    });

    test('finds the line being sung', () {
      expect(Lrc.activeIndex(lines, ms(0)), 0);
      expect(Lrc.activeIndex(lines, ms(9999)), 0);
      expect(Lrc.activeIndex(lines, ms(10000)), 1);
      expect(Lrc.activeIndex(lines, ms(30000)), 2);
    });

    test('sweeps a plain line linearly', () {
      final line = lines.first;
      expect(Lrc.fillOf(line, ms(0)), 0);
      expect(Lrc.fillOf(line, ms(5000)), closeTo(0.5, 0.001));
      expect(Lrc.fillOf(line, ms(10000)), 1);
      expect(Lrc.fillOf(line, ms(99999)), 1);
    });

    test('measures a word-synced line word by word', () {
      final line = parse(
        '[00:10.00]<00:10.00>Hold <00:10.50>my <00:10.90>hand',
        duration: ms(14000),
      ).single;
      expect(Lrc.fillOf(line, ms(10000)), 0);
      // Weighted by how long each word is held: "Hold" and "my" are brief, so
      // by 12s the fill is halfway even though three words have started.
      expect(Lrc.fillOf(line, ms(12000)), closeTo(0.5, 0.001));
      expect(Lrc.fillOf(line, ms(14000)), 1);
    });
  });

  group('plain-text view', () {
    test('drops the blank spacers used for instrumental breaks', () {
      final lines = parse('[00:00.00]one\n[00:05.00]\n[00:10.00]two');
      expect(Lyrics.plainOf(lines), 'one\ntwo');
    });
  });
}
