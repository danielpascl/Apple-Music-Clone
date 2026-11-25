import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../models/scrobble_track.dart';
import 'scrobbler.dart';

/// Last.fm, spoken to over the plain HTTP API rather than an SDK.
///
/// Every call is signed: the parameters are sorted by name, joined as
/// `keyvalue` pairs, the shared secret is appended and the whole string is
/// MD5'd. `format` and `callback` must never be part of that string — including
/// them produces a signature Last.fm rejects with error 13.
class LastfmScrobbler implements Scrobbler {
  LastfmScrobbler({
    required String Function() apiKey,
    required String Function() sharedSecret,
    required String Function() sessionKey,
    http.Client? client,
    Uri? endpoint,
  }) : _apiKey = apiKey,
       _sharedSecret = sharedSecret,
       _sessionKey = sessionKey,
       _client = client ?? http.Client(),
       _endpoint = endpoint ?? Uri.parse(_base);

  static const _base = 'https://ws.audioscrobbler.com/2.0/';

  final String Function() _apiKey;
  final String Function() _sharedSecret;
  final String Function() _sessionKey;
  final http.Client _client;
  final Uri _endpoint;

  @override
  String get name => 'Last.fm';

  @override
  bool get isConfigured =>
      _apiKey().trim().isNotEmpty && _sessionKey().trim().isNotEmpty;

  /// True when the app has a key and secret but the listener has not connected
  /// their account yet. Settings uses this to show the connect button instead
  /// of the toggle.
  bool get canAuthorize =>
      _apiKey().trim().isNotEmpty && _sharedSecret().trim().isNotEmpty;

  /// The page the listener has to open to grant access. Returned as a [Uri] so
  /// the caller decides how to open it.
  static Uri authUri(String apiKey, String token) => Uri.parse(
    'https://www.last.fm/api/auth/?api_key=${Uri.encodeQueryComponent(apiKey)}'
    '&token=${Uri.encodeQueryComponent(token)}',
  );

  /// Asks for a request token, which the auth page then attaches to the
  /// listener's account.
  Future<String?> requestToken() async {
    final response = await _call('auth.getToken');
    if (response == null) return null;
    final token = '${response['token'] ?? ''}'.trim();
    return token.isEmpty ? null : token;
  }

  /// Trades an authorised token for the long-lived session key. Tokens expire
  /// after an hour and only work once.
  Future<String?> createSession(String token) async {
    final response = await _call('auth.getSession', {'token': token});
    if (response == null) return null;
    final session = response['session'];
    if (session is! Map) return null;
    final key = '${session['key'] ?? ''}'.trim();
    return key.isEmpty ? null : key;
  }

  @override
  Future<ScrobbleResult> nowPlaying(ScrobbleTrack track) async {
    final response = await _call('track.updateNowPlaying', {
      ..._trackParams(track, index: null),
    });
    return _interpret(response, isNowPlaying: true);
  }

  @override
  Future<ScrobbleResult> scrobble(List<ScrobbleTrack> tracks) async {
    if (tracks.isEmpty) return const ScrobbleResult.ok();
    // The API caps a batch at 50; a longer backlog is drained by the queue
    // sending the rest on the next pass.
    final batch = tracks.take(50).toList();
    final params = <String, String>{};
    for (var i = 0; i < batch.length; i++) {
      params.addAll(_trackParams(batch[i], index: i));
    }
    final response = await _call('track.scrobble', params);
    return _interpret(response);
  }

  /// Marks or unmarks a track as loved. Not part of [Scrobbler] because
  /// ListenBrainz has no equivalent.
  Future<bool> setLoved(ScrobbleTrack track, bool loved) async {
    final response = await _call(loved ? 'track.love' : 'track.unlove', {
      ..._trackParams(track, index: null),
    });
    return response != null;
  }

  /// One track's fields, keyed `artist[0]` / `artist` depending on whether the
  /// call takes a batch. The indexed form is required by `track.scrobble` even
  /// for a single listen.
  Map<String, String> _trackParams(ScrobbleTrack track, {required int? index}) {
    final suffix = index == null ? '' : '[$index]';
    return {
      'artist$suffix': track.artist,
      'track$suffix': track.title,
      if (track.album.isNotEmpty) 'album$suffix': track.album,
      if (track.albumArtist.isNotEmpty) 'albumArtist$suffix': track.albumArtist,
      if (track.duration != null)
        'duration$suffix': '${track.duration!.inSeconds}',
      if (index != null)
        'timestamp$suffix': '${track.playedAt.millisecondsSinceEpoch ~/ 1000}',
      // Tells Last.fm the listener chose this deliberately, which keeps it from
      // discarding plays that look like a single track on repeat.
      if (index != null) 'chosenByUser$suffix': '1',
    };
  }

  /// Signs and posts one API call. Returns the decoded body, or null when the
  /// call failed in a way the caller can only report.
  ///
  /// Last.fm reports its failures inside the body while often using a non-2xx
  /// status, so the body is decoded whatever the status was: throwing it away
  /// would turn "invalid session key" into an endless retry.
  Future<Map<String, dynamic>?> _call(
    String method, [
    Map<String, String> extra = const {},
  ]) async {
    final key = _apiKey().trim();
    final secret = _sharedSecret().trim();
    if (key.isEmpty || secret.isEmpty) return null;

    final params = <String, String>{'method': method, 'api_key': key, ...extra};
    // A session-bound method needs the key in the signature as well.
    if (method != 'auth.getToken' && method != 'auth.getSession') {
      final session = _sessionKey().trim();
      if (session.isEmpty) return null;
      params['sk'] = session;
    }
    params['api_sig'] = sign(params, secret);
    params['format'] = 'json';

    try {
      final response = await _client.post(_endpoint, body: params);
      final raw = jsonDecode(response.body);
      if (raw is! Map<String, dynamic>) return null;
      // An error code is authoritative whatever the HTTP status says.
      if (raw['error'] != null) return raw;
      final ok = response.statusCode >= 200 && response.statusCode < 300;
      return ok ? raw : null;
    } catch (_) {
      return null;
    }
  }

  /// The signature Last.fm expects for [params] with [secret].
  ///
  /// Exposed for tests: the ordering and the excluded keys are the whole
  /// contract, and getting them wrong is silent until the API answers error 13.
  static String sign(Map<String, String> params, String secret) {
    const excluded = {'format', 'callback', 'api_sig'};
    final keys = params.keys.where((key) => !excluded.contains(key)).toList()
      ..sort();
    final buffer = StringBuffer();
    for (final key in keys) {
      buffer.write(key);
      buffer.write(params[key]);
    }
    buffer.write(secret);
    return md5.convert(utf8.encode(buffer.toString())).toString();
  }

  /// Turns a response into an outcome. Last.fm answers 200 even for failures,
  /// putting the code in `error`, so the status alone is not enough.
  ScrobbleResult _interpret(
    Map<String, dynamic>? response, {
    bool isNowPlaying = false,
  }) {
    if (response == null) {
      return const ScrobbleResult(
        ScrobbleOutcome.retry,
        message: 'No response',
      );
    }
    final code = int.tryParse('${response['error'] ?? ''}');
    if (code != null) {
      final message = '${response['message'] ?? 'Error $code'}';
      return switch (code) {
        // Invalid session: the listener has to authorise again.
        9 => ScrobbleResult(ScrobbleOutcome.unauthorized, message: message),
        // Service offline, temporarily unavailable, rate limited.
        11 ||
        16 ||
        29 => ScrobbleResult(ScrobbleOutcome.retry, message: message),
        // 6 = not found, 8 = operation failed: sending it again changes nothing.
        _ => ScrobbleResult(ScrobbleOutcome.ignored, message: message),
      };
    }

    if (isNowPlaying) return const ScrobbleResult.ok();

    final container = response['scrobbles'];
    if (container is! Map) return const ScrobbleResult.ok();
    final raw = container['scrobble'];
    final entries = raw is List ? raw : [raw];
    for (final entry in entries) {
      if (entry is! Map) continue;
      final ignored = entry['ignoredMessage'];
      final reason = ignored is Map
          ? (int.tryParse('${ignored['code']}') ?? 0)
          : 0;
      if (reason != 0) {
        return ScrobbleResult(
          ScrobbleOutcome.ignored,
          message: ignored is Map
              ? '${ignored['#text'] ?? 'Ignored'}'
              : 'Ignored',
        );
      }
    }
    return const ScrobbleResult.ok();
  }
}
