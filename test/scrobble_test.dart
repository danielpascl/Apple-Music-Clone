import 'dart:convert';

import 'package:aria/models/scrobble_track.dart';
import 'package:aria/models/song.dart';
import 'package:aria/services/app_settings.dart';
import 'package:aria/services/lastfm_scrobbler.dart';
import 'package:aria/services/listen_stats.dart';
import 'package:aria/services/listenbrainz_scrobbler.dart';
import 'package:aria/services/scrobble_service.dart';
import 'package:aria/services/scrobbler.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _song = Song(
  id: 'vid1',
  title: 'Sunset Lover',
  artist: 'Petit Biscuit',
  album: 'Presence',
  imageUrl: '',
  duration: Duration(seconds: 212),
);

const _startedAt = 1700000000000;

ScrobbleTrack _track({int at = _startedAt}) => ScrobbleTrack.fromSong(
  _song,
  playedAt: DateTime.fromMillisecondsSinceEpoch(at),
)!;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('ScrobbleTrack', () {
    test('carries the fields both services need', () {
      final track = _track();
      expect(track.artist, 'Petit Biscuit');
      expect(track.title, 'Sunset Lover');
      expect(track.album, 'Presence');
      expect(track.duration, const Duration(seconds: 212));
      expect(track.playedAt.millisecondsSinceEpoch, _startedAt);
    });

    test('refuses rows no service would accept', () {
      const untitled = Song(
        id: 'x',
        title: '',
        artist: 'Someone',
        album: '',
        imageUrl: '',
        duration: Duration(seconds: 100),
      );
      expect(
        ScrobbleTrack.fromSong(untitled, playedAt: DateTime(2026)),
        isNull,
      );
    });

    test('skips local files', () {
      const local = Song(
        id: 'local:abc',
        title: 'Mine',
        artist: 'Me',
        album: '',
        imageUrl: '',
        duration: Duration(seconds: 90),
      );
      expect(ScrobbleTrack.fromSong(local, playedAt: DateTime(2026)), isNull);
    });

    test('round-trips through json for the offline queue', () {
      final restored = ScrobbleTrack.fromJson(_track().toJson())!;
      expect(restored.key, _track().key);
      expect(restored.duration, const Duration(seconds: 212));
      expect(restored.album, 'Presence');
    });

    test('two listens a few seconds apart are different keys', () {
      expect(_track().key, isNot(_track(at: _startedAt + 5000).key));
    });
  });

  group('LastfmScrobbler signature', () {
    test('is order-independent over the parameters', () {
      final signature = LastfmScrobbler.sign({
        'method': 'track.scrobble',
        'api_key': 'abc',
        'artist': 'A',
      }, 'secret');
      expect(signature, hasLength(32));
      expect(
        signature,
        LastfmScrobbler.sign({
          'artist': 'A',
          'api_key': 'abc',
          'method': 'track.scrobble',
        }, 'secret'),
      );
      expect(signature, isNot(LastfmScrobbler.sign({'artist': 'A'}, 'secret')));
    });

    test('never signs format or callback', () {
      final base = LastfmScrobbler.sign({'method': 'x', 'api_key': 'k'}, 's');
      final withExtras = LastfmScrobbler.sign({
        'method': 'x',
        'api_key': 'k',
        'format': 'json',
        'callback': 'cb',
      }, 's');
      expect(withExtras, base);
    });
  });

  group('ListenBrainzScrobbler', () {
    test('sends a listen with the token header', () async {
      late http.Request captured;
      final scrobbler = ListenBrainzScrobbler(
        token: () => 'tok',
        client: MockClient((request) async {
          captured = request;
          return http.Response('{"status":"ok"}', 200);
        }),
      );
      final result = await scrobbler.scrobble([_track()]);
      expect(result.outcome, ScrobbleOutcome.ok);
      expect(captured.headers['Authorization'], 'Token tok');
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['listen_type'], 'import');
      final payload = (body['payload'] as List).single as Map<String, dynamic>;
      expect(payload['listened_at'], _startedAt ~/ 1000);
      final metadata = payload['track_metadata'] as Map<String, dynamic>;
      expect(metadata['artist_name'], 'Petit Biscuit');
      expect(metadata['track_name'], 'Sunset Lover');
      expect(metadata['release_name'], 'Presence');
    });

    test('marks now playing without a timestamp', () async {
      late http.Request captured;
      final scrobbler = ListenBrainzScrobbler(
        token: () => 'tok',
        client: MockClient((request) async {
          captured = request;
          return http.Response('{"status":"ok"}', 200);
        }),
      );
      await scrobbler.nowPlaying(_track());
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['listen_type'], 'playing_now');
      final payload = (body['payload'] as List).single as Map<String, dynamic>;
      expect(payload.containsKey('listened_at'), isFalse);
    });

    test('a revoked token is not retried', () async {
      final scrobbler = ListenBrainzScrobbler(
        token: () => 'bad',
        client: MockClient(
          (_) async => http.Response('{"error":"Invalid token"}', 401),
        ),
      );
      final result = await scrobbler.scrobble([_track()]);
      expect(result.outcome, ScrobbleOutcome.unauthorized);
      expect(result.message, 'Invalid token');
    });

    test('a server error is retried', () async {
      final scrobbler = ListenBrainzScrobbler(
        token: () => 'tok',
        client: MockClient((_) async => http.Response('oops', 502)),
      );
      expect(
        (await scrobbler.scrobble([_track()])).outcome,
        ScrobbleOutcome.retry,
      );
    });

    test('no token means nothing is sent', () async {
      var calls = 0;
      final scrobbler = ListenBrainzScrobbler(
        token: () => '',
        client: MockClient((_) async {
          calls++;
          return http.Response('{"status":"ok"}', 200);
        }),
      );
      expect(scrobbler.isConfigured, isFalse);
      expect(
        (await scrobbler.scrobble([_track()])).outcome,
        ScrobbleOutcome.unauthorized,
      );
      expect(calls, 0);
    });
  });

  group('LastfmScrobbler transport', () {
    test('indexes fields for a batch and signs the call', () async {
      late Map<String, String> form;
      final scrobbler = LastfmScrobbler(
        apiKey: () => 'key',
        sharedSecret: () => 'secret',
        sessionKey: () => 'sess',
        client: MockClient((request) async {
          form = request.bodyFields;
          return http.Response(
            '{"scrobbles":{"scrobble":{"ignoredMessage":{"code":0}}}}',
            200,
          );
        }),
      );
      final result = await scrobbler.scrobble([_track(), _track()]);
      expect(result.outcome, ScrobbleOutcome.ok);
      expect(form['artist[0]'], 'Petit Biscuit');
      expect(form['track[1]'], 'Sunset Lover');
      expect(form['timestamp[0]'], '${_startedAt ~/ 1000}');
      expect(form['chosenByUser[0]'], '1');
      expect(form['album[0]'], 'Presence');
      expect(form['sk'], 'sess');
      expect(form['format'], 'json');
      expect(form['api_sig'], hasLength(32));
      final signed = Map<String, String>.from(form)..remove('format');
      expect(form['api_sig'], LastfmScrobbler.sign(signed, 'secret'));
    });

    test('a refused listen comes back as ignored', () async {
      final scrobbler = LastfmScrobbler(
        apiKey: () => 'key',
        sharedSecret: () => 'secret',
        sessionKey: () => 'sess',
        client: MockClient(
          (_) async => http.Response(
            '{"scrobbles":{"scrobble":{"ignoredMessage":'
            '{"code":3,"#text":"Invalid time"}}}}',
            200,
          ),
        ),
      );
      final result = await scrobbler.scrobble([_track()]);
      expect(result.outcome, ScrobbleOutcome.ignored);
      expect(result.message, 'Invalid time');
    });

    test('error 9 asks for a reauthorisation', () async {
      final scrobbler = LastfmScrobbler(
        apiKey: () => 'key',
        sharedSecret: () => 'secret',
        sessionKey: () => 'stale',
        client: MockClient(
          (_) async =>
              http.Response('{"error":9,"message":"Invalid session key"}', 403),
        ),
      );
      expect(
        (await scrobbler.scrobble([_track()])).outcome,
        ScrobbleOutcome.unauthorized,
      );
    });

    test('error 29 is retryable', () async {
      final scrobbler = LastfmScrobbler(
        apiKey: () => 'key',
        sharedSecret: () => 'secret',
        sessionKey: () => 'sess',
        client: MockClient(
          (_) async => http.Response(
            '{"error":29,"message":"Rate limit exceeded"}',
            200,
          ),
        ),
      );
      expect(
        (await scrobbler.scrobble([_track()])).outcome,
        ScrobbleOutcome.retry,
      );
    });

    test('a batch is capped at fifty listens', () async {
      var artists = 0;
      final scrobbler = LastfmScrobbler(
        apiKey: () => 'key',
        sharedSecret: () => 'secret',
        sessionKey: () => 'sess',
        client: MockClient((request) async {
          artists = request.bodyFields.keys
              .where((k) => k.startsWith('artist['))
              .length;
          return http.Response('{"scrobbles":{"scrobble":[]}}', 200);
        }),
      );
      await scrobbler.scrobble([
        for (var i = 0; i < 60; i++) _track(at: _startedAt + i * 1000),
      ]);
      expect(artists, 50);
    });

    test('without a session nothing is sent', () async {
      var calls = 0;
      final scrobbler = LastfmScrobbler(
        apiKey: () => 'key',
        sharedSecret: () => 'secret',
        sessionKey: () => '',
        client: MockClient((_) async {
          calls++;
          return http.Response('{}', 200);
        }),
      );
      expect(scrobbler.isConfigured, isFalse);
      expect(
        (await scrobbler.scrobble([_track()])).outcome,
        ScrobbleOutcome.retry,
      );
      expect(calls, 0);
    });
  });

  group('ScrobbleService', () {
    Future<ScrobbleService> boot({
      required Scrobbler backend,
      AppSettings? settings,
      SharedPreferences? prefs,
      ListenStats? stats,
      Song? current,
    }) async {
      final service = ScrobbleService(
        settings: settings!,
        stats: stats!,
        prefs: prefs,
        listenBrainz: backend,
      );
      await service.start(_FakePlayer(), () => current);
      return service;
    }

    Future<AppSettings> connected() async {
      final settings = AppSettings();
      await settings.load();
      await settings.setListenBrainzToken('tok');
      await settings.setListenBrainzEnabled(true);
      return settings;
    }

    test('stays dormant while no service is switched on', () async {
      final prefs = await SharedPreferences.getInstance();
      final settings = AppSettings();
      await settings.load();
      final fake = _FakeScrobbler();
      final stats = ListenStats(prefs: prefs);
      final service = await boot(
        backend: fake,
        settings: settings,
        prefs: prefs,
        stats: stats,
        current: _song,
      );
      stats.onCredit?.call(_song);
      await Future<void>.delayed(Duration.zero);
      expect(fake.sent, isEmpty);
      expect(fake.playingNow, isEmpty);
      expect(service.pendingCount, 0);
      service.dispose();
    });

    test('delivers a credited listen once a token is connected', () async {
      final prefs = await SharedPreferences.getInstance();
      final settings = await connected();
      final fake = _FakeScrobbler();
      final stats = ListenStats(prefs: prefs);
      final service = await boot(
        backend: fake,
        settings: settings,
        prefs: prefs,
        stats: stats,
        current: _song,
      );
      stats.onCredit?.call(_song);
      await Future<void>.delayed(Duration.zero);
      expect(fake.sent, hasLength(1));
      expect(fake.sent.single.title, 'Sunset Lover');
      expect(service.pendingCount, 0);
      service.dispose();
    });

    test('reports now playing once per track', () async {
      final prefs = await SharedPreferences.getInstance();
      final settings = await connected();
      final fake = _FakeScrobbler();
      final player = _FakePlayer();
      final service = ScrobbleService(
        settings: settings,
        stats: ListenStats(prefs: prefs),
        prefs: prefs,
        listenBrainz: fake,
      );
      await service.start(player, () => _song);
      player.ping();
      player.ping();
      await Future<void>.delayed(Duration.zero);
      expect(fake.playingNow, hasLength(1));
      service.dispose();
    });

    test('now playing is skipped when the listener turned it off', () async {
      final prefs = await SharedPreferences.getInstance();
      final settings = await connected();
      await settings.setScrobbleNowPlaying(false);
      final fake = _FakeScrobbler();
      final service = await boot(
        backend: fake,
        settings: settings,
        prefs: prefs,
        stats: ListenStats(prefs: prefs),
        current: _song,
      );
      await Future<void>.delayed(Duration.zero);
      expect(fake.playingNow, isEmpty);
      service.dispose();
    });

    test('a retryable failure keeps the listen queued', () async {
      final prefs = await SharedPreferences.getInstance();
      final settings = await connected();
      final fake = _FakeScrobbler(outcome: ScrobbleOutcome.retry);
      final stats = ListenStats(prefs: prefs);
      final service = await boot(
        backend: fake,
        settings: settings,
        prefs: prefs,
        stats: stats,
      );
      stats.onCredit?.call(_song);
      await Future<void>.delayed(Duration.zero);
      expect(service.pendingCount, 1);
      expect(service.status, 'fake');
      service.dispose();
    });

    test('a dead token drops the listen instead of hoarding it', () async {
      final prefs = await SharedPreferences.getInstance();
      final settings = await connected();
      final fake = _FakeScrobbler(outcome: ScrobbleOutcome.unauthorized);
      final stats = ListenStats(prefs: prefs);
      final service = await boot(
        backend: fake,
        settings: settings,
        prefs: prefs,
        stats: stats,
      );
      stats.onCredit?.call(_song);
      await Future<void>.delayed(Duration.zero);
      expect(service.pendingCount, 0);
      expect(service.status, 'fake');
      service.dispose();
    });

    test('an undelivered listen survives a relaunch', () async {
      final prefs = await SharedPreferences.getInstance();
      final settings = await connected();
      final stats = ListenStats(prefs: prefs);
      final first = await boot(
        backend: _FakeScrobbler(outcome: ScrobbleOutcome.retry),
        settings: settings,
        prefs: prefs,
        stats: stats,
      );
      stats.onCredit?.call(_song);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(first.pendingCount, 1);
      first.dispose();

      final recovered = _FakeScrobbler();
      final second = await boot(
        backend: recovered,
        settings: settings,
        prefs: prefs,
        stats: ListenStats(prefs: prefs),
      );
      await Future<void>.delayed(Duration.zero);
      expect(recovered.sent, hasLength(1));
      expect(second.pendingCount, 0);
      second.dispose();
    });
  });
}

class _FakePlayer extends ChangeNotifier {
  void ping() => notifyListeners();
}

class _FakeScrobbler implements Scrobbler {
  _FakeScrobbler({this.outcome = ScrobbleOutcome.ok});

  final ScrobbleOutcome outcome;
  final sent = <ScrobbleTrack>[];
  final playingNow = <ScrobbleTrack>[];

  @override
  String get name => 'ListenBrainz';

  @override
  bool get isConfigured => true;

  @override
  Future<ScrobbleResult> nowPlaying(ScrobbleTrack track) async {
    playingNow.add(track);
    return ScrobbleResult(outcome, message: 'fake');
  }

  @override
  Future<ScrobbleResult> scrobble(List<ScrobbleTrack> tracks) async {
    sent.addAll(tracks);
    return ScrobbleResult(outcome, message: 'fake');
  }
}
