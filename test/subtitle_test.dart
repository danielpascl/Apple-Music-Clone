import 'package:aria/models/subtitle.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SubtitleCue', () {
    const cue = SubtitleCue(
      start: Duration(seconds: 1),
      end: Duration(seconds: 3),
      text: 'hello',
    );

    test('covers its own span inclusively', () {
      expect(cue.covers(const Duration(milliseconds: 999)), isFalse);
      expect(cue.covers(const Duration(seconds: 1)), isTrue);
      expect(cue.covers(const Duration(seconds: 2)), isTrue);
      expect(cue.covers(const Duration(seconds: 3)), isTrue);
      expect(cue.covers(const Duration(milliseconds: 3001)), isFalse);
    });
  });

  group('SRT', () {
    test('parses ordinals, comma decimals and multi-line bodies', () {
      final track = SubtitleTrack.parse('''
1
00:00:01,500 --> 00:00:03,000
First line

2
00:01:02,250 --> 00:01:04,000
Second line
continues here
''');

      expect(track.cues, hasLength(2));
      expect(track.cues.first.start, const Duration(milliseconds: 1500));
      expect(track.cues.first.end, const Duration(seconds: 3));
      expect(track.cues.first.text, 'First line');
      expect(
        track.cues.last.start,
        const Duration(minutes: 1, seconds: 2, milliseconds: 250),
      );
      expect(track.cues.last.text, 'Second line continues here');
    });

    test('parses blocks with no ordinal', () {
      final track = SubtitleTrack.parse('''
00:00:05,000 --> 00:00:06,000
No ordinal here
''');

      expect(track.cues, hasLength(1));
      expect(track.cues.single.text, 'No ordinal here');
      expect(track.cues.single.start, const Duration(seconds: 5));
    });

    test('parses dot decimals', () {
      final track = SubtitleTrack.parse(
        '00:00:01.100 --> 00:00:02.200\nDots\n',
      );
      expect(track.cues.single.start, const Duration(milliseconds: 1100));
      expect(track.cues.single.end, const Duration(milliseconds: 2200));
    });

    test('handles CRLF line endings', () {
      final track = SubtitleTrack.parse(
        '1\r\n00:00:01,000 --> 00:00:02,000\r\nWindows\r\n',
      );
      expect(track.cues.single.text, 'Windows');
    });

    test('strips inline tags and unescapes entities', () {
      final track = SubtitleTrack.parse('''
1
00:00:01,000 --> 00:00:02,000
<i>Italic</i> and <b>bold</b>
{\\an8}Top &amp; bottom&nbsp;line
''');

      expect(track.cues.single.text, 'Italic and bold Top & bottom line');
    });

    test('drops zero-length and reversed cues', () {
      final track = SubtitleTrack.parse('''
1
00:00:01,000 --> 00:00:01,000
Zero length

2
00:00:05,000 --> 00:00:04,000
Reversed

3
00:00:09,000 --> 00:00:10,000
Kept
''');

      expect(track.cues, hasLength(1));
      expect(track.cues.single.text, 'Kept');
    });

    test('drops cues with no text', () {
      final track = SubtitleTrack.parse('''
1
00:00:01,000 --> 00:00:02,000

2
00:00:03,000 --> 00:00:04,000
<br>
''');

      expect(track.isEmpty, isTrue);
    });

    test('ignores junk blocks without a timestamp', () {
      final track = SubtitleTrack.parse('''
random header text

1
00:00:01,000 --> 00:00:02,000
Real cue
''');

      expect(track.cues, hasLength(1));
      expect(track.cues.single.text, 'Real cue');
    });
  });

  group('WebVTT', () {
    test('skips the header, NOTE and STYLE blocks', () {
      final track = SubtitleTrack.parse('''WEBVTT

NOTE this is a comment
spanning two lines

STYLE
::cue { color: white }

00:00:01.000 --> 00:00:02.000
First cue
''');

      expect(track.cues, hasLength(1));
      expect(track.cues.single.text, 'First cue');
    });

    test('parses cue identifiers', () {
      final track = SubtitleTrack.parse('''WEBVTT

intro-1
00:00:01.000 --> 00:00:02.500
With identifier
''');

      expect(track.cues.single.text, 'With identifier');
      expect(track.cues.single.end, const Duration(milliseconds: 2500));
    });

    test('parses timestamps without hours', () {
      final track = SubtitleTrack.parse('''WEBVTT

01:05.000 --> 01:07.000
No hours
''');

      expect(track.cues.single.start, const Duration(minutes: 1, seconds: 5));
      expect(track.cues.single.end, const Duration(minutes: 1, seconds: 7));
    });

    test('parses timestamps with hours', () {
      final track = SubtitleTrack.parse('''WEBVTT

01:00:05.000 --> 01:00:07.000
One hour in
''');

      expect(
        track.cues.single.start,
        const Duration(hours: 1, seconds: 5),
      );
    });

    test('ignores cue settings after the end timestamp', () {
      final track = SubtitleTrack.parse('''WEBVTT

00:00:01.000 --> 00:00:02.000 align:start position:10%
Positioned
''');

      expect(track.cues.single.text, 'Positioned');
      expect(track.cues.single.end, const Duration(seconds: 2));
    });

    test('strips VTT voice and class tags', () {
      final track = SubtitleTrack.parse('''WEBVTT

00:00:01.000 --> 00:00:02.000
<v Narrator>He said <c.yellow>hello</c>
''');

      expect(track.cues.single.text, 'He said hello');
    });

    test('unescapes &#39; and &#10;', () {
      final track = SubtitleTrack.parse('''WEBVTT

00:00:01.000 --> 00:00:02.000
It&#39;s a&#10;test
''');

      expect(track.cues.single.text, "It's a test");
    });
  });

  group('detection and lookup', () {
    test('detects VTT by content when the header has leading space', () {
      final track = SubtitleTrack.parse(
        '  WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nSpaced header\n',
      );
      expect(track.cues.single.text, 'Spaced header');
    });

    test('strips a UTF-8 BOM before detecting', () {
      final track = SubtitleTrack.parse(
        '\uFEFFWEBVTT\n\n00:00:01.000 --> 00:00:02.000\nBom\n',
      );
      expect(track.cues.single.text, 'Bom');
    });

    test('treats timestamp-with-comma as SRT even without a header', () {
      final track = SubtitleTrack.parse(
        '00:00:01,000 --> 00:00:02,000\nComma\n',
      );
      expect(track.cues.single.text, 'Comma');
    });

    test('sorts cues by start time', () {
      final track = SubtitleTrack.parse('''
1
00:00:09,000 --> 00:00:10,000
Later

2
00:00:01,000 --> 00:00:02,000
Earlier
''');

      expect(track.cues.first.text, 'Earlier');
      expect(track.cues.last.text, 'Later');
    });

    test('cueAt finds hits, misses and boundaries', () {
      final track = SubtitleTrack.parse('''
1
00:00:01,000 --> 00:00:02,000
One

2
00:00:05,000 --> 00:00:06,000
Two
''');

      expect(track.cueAt(const Duration(milliseconds: 1500))?.text, 'One');
      expect(track.cueAt(const Duration(milliseconds: 2000))?.text, 'One');
      expect(track.cueAt(const Duration(milliseconds: 3000)), isNull);
      expect(track.cueAt(const Duration(milliseconds: 5000))?.text, 'Two');
      expect(track.cueAt(const Duration(milliseconds: 6000))?.text, 'Two');
      expect(track.cueAt(const Duration(seconds: 7)), isNull);
      expect(track.cueAt(Duration.zero), isNull);
    });

    test('cueAt on an empty track returns null', () {
      const track = SubtitleTrack(cues: [], label: 'empty');
      expect(track.isEmpty, isTrue);
      expect(track.cueAt(const Duration(seconds: 1)), isNull);
    });

    test('an empty source yields an empty track', () {
      expect(SubtitleTrack.parse('').isEmpty, isTrue);
      expect(SubtitleTrack.parse('   \n\n  ').isEmpty, isTrue);
    });

    test('keeps the supplied label', () {
      final track = SubtitleTrack.parse(
        '00:00:01,000 --> 00:00:02,000\nx',
        label: 'English',
      );
      expect(track.label, 'English');
    });

    test('clean joins lines and trims', () {
      expect(SubtitleTrack.clean('  a  \n\n  b  '), 'a b');
      expect(SubtitleTrack.clean('<i></i>'), '');
    });
  });
}
