import 'dart:convert';

import 'package:aria/models/song.dart';
import 'package:aria/services/yt_music_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  200,
  headers: {'content-type': 'application/json'},
);

const _song = Song(
  id: 'vid00000001',
  title: 'A Song',
  artist: 'An Artist',
  album: 'An Album',
  imageUrl: '',
  duration: Duration(minutes: 3),
);

Map<String, dynamic> _format(
  String mime,
  int height, {
  int bitrate = 1000000,
  String url = 'https://cdn.example/v',
}) => {'mimeType': mime, 'height': height, 'bitrate': bitrate, 'url': url};

/// A player body whose `formats` list is [formats] and whose `videoDetails`
/// may carry a music video type.
Map<String, dynamic> _player(
  List<Map<String, dynamic>> formats, {
  String? musicVideoType,
  List<Map<String, dynamic>> captionTracks = const [],
}) => {
  'streamingData': {'formats': formats},
  if (musicVideoType != null)
    'playerOverlays': {
      'playerOverlayRenderer': {
        'browse': {
          'videoDetails': {'musicVideoType': musicVideoType},
        },
      },
    },
  if (captionTracks.isNotEmpty)
    'captions': {
      'playerCaptionsTracklistRenderer': {'captionTracks': captionTracks},
    },
};

/// Routes the visitor fetch, the player request and the caption fetch through
/// one client so a test can assert on which happened.
MockClient _client(
  Map<String, dynamic> player, {
  String captions = '',
  List<String>? log,
}) {
  return MockClient((req) async {
    if (req.method == 'GET' && req.url.path == '/') {
      return http.Response(
        '<script>var x = {"VISITOR_DATA":"visit123"};</script>',
        200,
      );
    }
    if (req.url.path.endsWith('/player')) return _json(player);
    if (req.url.path == '/api/timedtext') {
      log?.add(req.url.query);
      return http.Response(captions, 200);
    }
    return http.Response('{}', 404);
  });
}

void main() {
  test('videoUrl prefers the higher mp4 over a taller WebM', () async {
    final api = YtMusicApi(
      client: _client(
        _player([
          _format('video/webm; codecs="vp9"', 1080, bitrate: 4000000),
          _format('video/mp4; codecs="avc1"', 720, url: 'https://cdn/mp4'),
          _format('audio/mp4; codecs="mp4a"', 0),
        ]),
      ),
    );

    expect(await api.videoUrl(_song), 'https://cdn/mp4');
  });

  test('videoUrl picks the highest muxed rendition of one codec', () async {
    final api = YtMusicApi(
      client: _client(
        _player([
          _format('video/mp4', 360, url: 'https://cdn/360'),
          _format('video/mp4', 720, url: 'https://cdn/720'),
        ]),
      ),
    );

    expect(await api.videoUrl(_song), 'https://cdn/720');
  });

  test('videoUrl ignores formats without a url', () async {
    final api = YtMusicApi(
      client: _client(
        _player([
          {'mimeType': 'video/mp4', 'height': 720},
          _format('video/mp4', 360, url: 'https://cdn/only'),
        ]),
      ),
    );

    expect(await api.videoUrl(_song), 'https://cdn/only');
  });

  test('videoUrl returns null for an audio-only response', () async {
    final api = YtMusicApi(client: _client(_player([_format('audio/mp4', 0)])));

    expect(await api.videoUrl(_song), isNull);
  });

  test('videoUrl caches so a second call does not re-request', () async {
    var calls = 0;
    final api = YtMusicApi(
      client: MockClient((req) async {
        if (req.method == 'GET' && req.url.path == '/') {
          return http.Response('{"VISITOR_DATA":"v"}', 200);
        }
        calls++;
        return _json(
          _player([_format('video/mp4', 720, url: 'https://cdn/x')]),
        );
      }),
    );

    expect(await api.videoUrl(_song), 'https://cdn/x');
    expect(await api.videoUrl(_song), 'https://cdn/x');
    expect(calls, 1);

    await api.videoUrl(_song, force: true);
    expect(calls, 2);
  });

  test('hasVideo rejects an art track', () async {
    final api = YtMusicApi(
      client: _client(
        _player([
          _format('video/mp4', 720),
        ], musicVideoType: 'MUSIC_VIDEO_TYPE_ATV'),
      ),
    );

    expect(await api.hasVideo(_song), isFalse);
  });

  test('hasVideo accepts a real music video', () async {
    final api = YtMusicApi(
      client: _client(
        _player([
          _format('video/mp4', 720),
        ], musicVideoType: 'MUSIC_VIDEO_TYPE_OMV'),
      ),
    );

    expect(await api.hasVideo(_song), isTrue);
  });

  test('hasVideo is false when there is no stream at all', () async {
    final api = YtMusicApi(client: _client(_player([])));
    expect(await api.hasVideo(_song), isFalse);
  });

  test('captionVtt requests the preferred language', () async {
    final log = <String>[];
    final api = YtMusicApi(
      client: _client(
        _player(
          [_format('video/mp4', 720)],
          captionTracks: [
            {
              'baseUrl': 'https://yt.example/api/timedtext?lang=id&v=1',
              'languageCode': 'id',
              'name': {'simpleText': 'Indonesian'},
            },
            {
              'baseUrl': 'https://yt.example/api/timedtext?lang=en&v=1',
              'languageCode': 'en',
              'name': {'simpleText': 'English'},
            },
          ],
        ),
        captions: 'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nHalo\n',
        log: log,
      ),
    );

    final vtt = await api.captionVtt(_song, language: 'en');

    expect(vtt, contains('Halo'));
    expect(log.single, contains('lang=en'));
  });

  test('captionVtt falls back to the first track', () async {
    final api = YtMusicApi(
      client: _client(
        _player(
          [_format('video/mp4', 720)],
          captionTracks: [
            {
              'baseUrl': 'https://yt.example/api/timedtext?lang=id',
              'languageCode': 'id',
            },
          ],
        ),
        captions: 'WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nHai\n',
      ),
    );

    expect(await api.captionVtt(_song, language: 'fr'), contains('Hai'));
  });

  test('captionLanguages lists tracks with readable labels', () async {
    final api = YtMusicApi(
      client: _client(
        _player(
          [_format('video/mp4', 720)],
          captionTracks: [
            {
              'baseUrl': 'https://yt.example/t?lang=en',
              'languageCode': 'en',
              'name': {'simpleText': 'English'},
            },
            {'baseUrl': 'https://yt.example/t?lang=id'},
          ],
        ),
      ),
    );

    final langs = await api.captionLanguages(_song);

    expect(langs, hasLength(2));
    expect(langs.first.lang, 'en');
    expect(langs.first.label, 'English');
    // No `languageCode`, but the URL still names the language.
    expect(langs.last.lang, 'id');
    expect(langs.last.label, 'id');
  });

  test('captionLanguages marks an unlabelled track unknown', () async {
    final api = YtMusicApi(
      client: _client(
        _player(
          [_format('video/mp4', 720)],
          captionTracks: [
            {'baseUrl': 'https://yt.example/t?x=1'},
          ],
        ),
      ),
    );

    final langs = await api.captionLanguages(_song);

    expect(langs.single.lang, 'und');
    expect(langs.single.label, 'Subtitles');
    expect(langs.single.url, 'https://yt.example/t?x=1&fmt=vtt');
  });

  test('captionVtt is null when the video has no captions', () async {
    final api = YtMusicApi(
      client: _client(_player([_format('video/mp4', 720)])),
    );

    expect(await api.captionVtt(_song), isNull);
    expect(await api.captionLanguages(_song), isEmpty);
  });

  test('a failing caption download is null, not a throw', () async {
    final api = YtMusicApi(
      client: MockClient((req) async {
        if (req.method == 'GET' && req.url.path == '/') {
          return http.Response('{"VISITOR_DATA":"v"}', 200);
        }
        if (req.url.path.endsWith('/player')) {
          return _json(
            _player(
              [_format('video/mp4', 720)],
              captionTracks: [
                {'baseUrl': 'https://yt.example/t', 'languageCode': 'en'},
              ],
            ),
          );
        }
        return http.Response('nope', 500);
      }),
    );

    expect(await api.captionVtt(_song), isNull);
  });
}
