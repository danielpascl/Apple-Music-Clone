import 'package:aria/services/hanzi.dart';
import 'package:aria/services/hanzi_tables.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('tables', () {
    test('key and value strings stay aligned', () {
      expect(hanziT2sKeys.length, hanziT2sValues.length);
      expect(hanziS2tKeys.length, hanziS2tValues.length);
      expect(hanziT2sKeys.length, greaterThan(2000));
      expect(hanziS2tKeys.length, greaterThan(2000));
    });

    test('no pair maps a character onto itself', () {
      for (var i = 0; i < hanziT2sKeys.length; i++) {
        expect(hanziT2sKeys[i], isNot(hanziT2sValues[i]));
      }
    });

    test('phrase rows are tab separated and keyed by two or more chars', () {
      for (final row in hanziT2sPhrases.split('\n')) {
        final parts = row.split('\t');
        expect(parts.length, 2);
        expect(parts[0].length, greaterThan(1));
      }
    });
  });

  group('detect', () {
    test('reads traditional lyrics as traditional', () {
      expect(Hanzi.detect('後來 我總算學會了如何去愛'), HanziScript.traditional);
    });

    test('reads simplified lyrics as simplified', () {
      expect(Hanzi.detect('后来 我总算学会了如何去爱'), HanziScript.simplified);
    });

    test('gives up on text without hanzi', () {
      expect(Hanzi.detect('nothing here'), HanziScript.none);
      expect(Hanzi.detect(''), HanziScript.none);
    });
  });

  group('conversion', () {
    test('traditional to simplified', () {
      expect(Hanzi.toSimplified('後來'), '后来');
      expect(Hanzi.toSimplified('時間'), '时间');
    });

    test('simplified to traditional', () {
      expect(Hanzi.toTraditional('后来'), '後來');
      expect(Hanzi.toTraditional('时间'), '時間');
    });

    test('leaves non hanzi alone', () {
      expect(Hanzi.toSimplified('Aria 123!'), 'Aria 123!');
      expect(Hanzi.toTraditional(''), '');
    });

    test('applies the phrase table before single characters', () {
      // 瞭 alone maps to 了, but the idiom keeps 了.
      expect(Hanzi.toSimplified('一目瞭然'), '一目了然');
      expect(Hanzi.toSimplified('旋轉乾坤之力'), '旋转乾坤之力');
    });

    test('is idempotent', () {
      const line = '後來 我總算學會了如何去愛';
      final once = Hanzi.toSimplified(line);
      expect(Hanzi.toSimplified(once), once);
      expect(Hanzi.toTraditional(once), line);
    });
  });

  group('match', () {
    test('rewrites only the opposite script', () {
      expect(Hanzi.match('後來', HanziScript.simplified), '后来');
      expect(Hanzi.match('後來', HanziScript.traditional), '後來');
    });

    test('keeps text when the target is unknown', () {
      expect(Hanzi.match('後來', HanziScript.none), '後來');
    });
  });

  group('isChinese', () {
    test('accepts hanzi', () {
      expect(Hanzi.isChinese('後來'), isTrue);
    });

    test('rejects Japanese and Korean', () {
      expect(Hanzi.isChinese('後來の歌'), isFalse);
      expect(Hanzi.isChinese('後來의 노래'), isFalse);
    });
  });

  group('targetFor', () {
    test('honours an explicit preference', () {
      expect(
        Hanzi.targetFor(preference: 'traditional', region: 'CN'),
        HanziScript.traditional,
      );
      expect(
        Hanzi.targetFor(preference: 'simplified', region: 'TW'),
        HanziScript.simplified,
      );
    });

    test('falls back to the market when automatic', () {
      expect(
        Hanzi.targetFor(preference: 'auto', region: 'TW'),
        HanziScript.traditional,
      );
      expect(
        Hanzi.targetFor(preference: 'auto', region: 'hk'),
        HanziScript.traditional,
      );
      expect(
        Hanzi.targetFor(preference: 'auto', region: 'ID'),
        HanziScript.simplified,
      );
    });
  });
}
