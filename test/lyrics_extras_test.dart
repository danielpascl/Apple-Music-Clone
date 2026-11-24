import 'dart:convert';

import 'package:aria/models/lyrics.dart';
import 'package:aria/services/lyrics_extras.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

List<LyricLine> _lines(List<String> texts) => [
  for (var i = 0; i < texts.length; i++)
    LyricLine(
      start: Duration(seconds: i * 3),
      end: Duration(seconds: i * 3 + 3),
      text: texts[i],
    ),
];

/// Builds a `dj=1` answer the way the endpoint does: `trans` is split at
/// sentence punctuation, and `src_translit` arrives as its own trailing entry.
String _answer(
  List<String> segments, {
  String? translit,
  String source = 'ja',
}) => jsonEncode({
  'sentences': [
    for (final segment in segments) {'trans': segment, 'orig': ''},
    if (translit != null) {'src_translit': translit},
  ],
  'src': source,
  'confidence': 1.0,
});

/// Records every request so a test can assert what was sent and how often.
class _Recorder {
  final requests = <Uri>[];

  MockClient client(String Function(Uri uri, int call) reply) =>
      MockClient((request) async {
        final uri = Uri.parse(request.url.toString());
        final body = Uri.splitQueryString(request.body);
        final combined = uri.replace(
          queryParameters: {...uri.queryParameters, ...body},
        );
        requests.add(combined);
        return http.Response.bytes(
          utf8.encode(reply(combined, requests.length)),
          200,
        );
      });
}

void main() {
  group('LyricsTranslator', () {
    test(
      'rejoins sentence segments so every line keeps its own answer',
      () async {
        final recorder = _Recorder();
        // The endpoint cuts at 。 and hands the separator back as an ASCII pipe,
        // so the sentence boundaries no longer line up with the sent lines.
        final translator = LyricsTranslator(
          client: recorder.client(
            (_, _) => _answer([
              'Run to the night.',
              ' |  I call your name.',
              ' |  Like I am sinking',
            ]),
          ),
        );

        final extras = await translator.extrasFor(
          _lines(['夜に駆ける。', '君の名前を呼ぶ。', '沈むように']),
          target: 'en',
          romanize: false,
        );

        expect(extras.translated, [
          'Run to the night.',
          'I call your name.',
          'Like I am sinking',
        ]);
        expect(extras.language, 'ja');
      },
    );

    test('reads the transliteration out of the sentence list', () async {
      final recorder = _Recorder();
      final translator = LyricsTranslator(
        client: recorder.client(
          (_, _) => _answer([
            'Run to the night | Call my name',
          ], translit: 'yoru ni kakeru | kimi no namae o yobu'),
        ),
      );

      final extras = await translator.extrasFor(
        _lines(['夜に駆ける', '君の名前を呼ぶ']),
        target: '',
        romanize: true,
      );

      expect(extras.romanized, ['yoru ni kakeru', 'kimi no namae o yobu']);
      // Translation was not asked for, so the discarded `tl=en` answer is not
      // handed back.
      expect(extras.translated, everyElement(isNull));
    });

    test('sends a target language even when only romanizing', () async {
      final recorder = _Recorder();
      final translator = LyricsTranslator(
        client: recorder.client(
          (_, _) => _answer(['a | b'], translit: 'a | b'),
        ),
      );

      await translator.extrasFor(
        _lines(['夜', '君']),
        target: '',
        romanize: true,
      );

      expect(recorder.requests.single.queryParameters['tl'], 'en');
      expect(recorder.requests.single.queryParameters['dt'], 'rm');
    });

    test('splits the batch when the answer does not line up', () async {
      final recorder = _Recorder();
      final translator = LyricsTranslator(
        client: recorder.client((uri, _) {
          // The two-line batch comes back as one segment with no separator, so
          // the counts disagree and the translator retries line by line.
          if (uri.queryParameters['q']!.contains('｜')) {
            return _answer(['one line for two']);
          }
          return _answer(['${uri.queryParameters['q']} translated']);
        }),
      );

      final extras = await translator.extrasFor(
        _lines(['夜', '君']),
        target: 'en',
        romanize: false,
      );

      expect(extras.translated, ['夜 translated', '君 translated']);
      expect(recorder.requests, hasLength(3));
    });

    test('an answer that only restates the line is dropped', () async {
      final translator = LyricsTranslator(
        client: _Recorder().client(
          (_, _) => _answer(['Hello | Hello'], translit: 'Hello | Hello'),
        ),
      );

      final extras = await translator.extrasFor(
        _lines(['Hello', 'Hello']),
        target: 'en',
        romanize: true,
      );

      expect(extras.translated, everyElement(isNull));
      expect(extras.romanized, everyElement(isNull));
      expect(extras.isEmpty, isTrue);
    });

    test('a failure yields nothing and is not cached', () async {
      var calls = 0;
      final translator = LyricsTranslator(
        client: MockClient((_) async {
          calls++;
          return http.Response('nope', 500);
        }),
      );

      final first = await translator.extrasFor(
        _lines(['夜']),
        target: 'en',
        romanize: false,
      );
      final second = await translator.extrasFor(
        _lines(['夜']),
        target: 'en',
        romanize: false,
      );

      expect(first.isEmpty, isTrue);
      expect(second.isEmpty, isTrue);
      expect(calls, 2);
    });

    test('a recent answer is reused for the same track', () async {
      final recorder = _Recorder();
      final translator = LyricsTranslator(
        client: recorder.client((_, _) => _answer(['translated'])),
      );

      await translator.extrasFor(
        _lines(['夜']),
        target: 'en',
        romanize: false,
        cacheKey: 'song-1',
      );
      final cached = await translator.extrasFor(
        _lines(['夜']),
        target: 'en',
        romanize: false,
        cacheKey: 'song-1',
      );

      expect(recorder.requests, hasLength(1));
      expect(cached.translated, ['translated']);

      translator.clear();
      await translator.extrasFor(
        _lines(['夜']),
        target: 'en',
        romanize: false,
        cacheKey: 'song-1',
      );
      expect(recorder.requests, hasLength(2));
    });

    test('blank and instrumental lines are never sent', () async {
      final recorder = _Recorder();
      final translator = LyricsTranslator(
        client: recorder.client((_, _) => _answer(['translated'])),
      );

      final extras = await translator.extrasFor(
        _lines(['♪', '', '夜']),
        target: 'en',
        romanize: false,
      );

      expect(recorder.requests.single.queryParameters['q'], '夜');
      expect(extras.translated, [null, null, 'translated']);
    });

    test('nothing is fetched when both extras are off', () async {
      var calls = 0;
      final translator = LyricsTranslator(
        client: MockClient((_) async {
          calls++;
          return http.Response(_answer(['x']), 200);
        }),
      );

      final extras = await translator.extrasFor(
        _lines(['夜']),
        target: '',
        romanize: false,
      );

      expect(extras.isEmpty, isTrue);
      expect(calls, 0);
    });

    test('traditional Chinese is asked for as zh-CN', () async {
      final recorder = _Recorder();
      final translator = LyricsTranslator(
        client: recorder.client((_, _) => _answer(['translated'])),
      );

      await translator.extrasFor(_lines(['夜']), target: 'zh', romanize: false);

      expect(recorder.requests.single.queryParameters['tl'], 'zh-CN');
    });
  });
}
