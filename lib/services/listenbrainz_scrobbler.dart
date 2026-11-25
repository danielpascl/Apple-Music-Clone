import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/scrobble_track.dart';
import 'scrobbler.dart';

/// ListenBrainz, the open listening-history service run by MetaBrainz.
///
/// Unlike Last.fm it needs no application key: every account issues its own
/// user token, so the app can be shipped without a secret baked into it and
/// without a redirect URL to register.
class ListenBrainzScrobbler implements Scrobbler {
  ListenBrainzScrobbler({
    required String Function() token,
    http.Client? client,
    Uri? endpoint,
  }) : _token = token,
       _client = client ?? http.Client(),
       _endpoint = endpoint ?? Uri.parse(_base);

  static const _base = 'https://api.listenbrainz.org/1/submit-listens';

  final String Function() _token;
  final http.Client _client;
  final Uri _endpoint;

  @override
  String get name => 'ListenBrainz';

  @override
  bool get isConfigured => _token().trim().isNotEmpty;

  @override
  Future<ScrobbleResult> nowPlaying(ScrobbleTrack track) {
    return _submit('playing_now', [
      {'track_metadata': _metadata(track)},
    ]);
  }

  @override
  Future<ScrobbleResult> scrobble(List<ScrobbleTrack> tracks) {
    if (tracks.isEmpty) return Future.value(const ScrobbleResult.ok());
    return _submit('import', [
      for (final track in tracks)
        {
          'listened_at': track.playedAt.millisecondsSinceEpoch ~/ 1000,
          'track_metadata': _metadata(track),
        },
    ]);
  }

  Map<String, dynamic> _metadata(ScrobbleTrack track) {
    return {
      'artist_name': track.artist,
      'track_name': track.title,
      if (track.album.isNotEmpty) 'release_name': track.album,
      'additional_info': {
        if (track.duration != null)
          'duration_ms': track.duration!.inMilliseconds,
        'submission_client': 'Aria',
        'media_player': 'Aria',
      },
    };
  }

  Future<ScrobbleResult> _submit(
    String listenType,
    List<Map<String, dynamic>> payload,
  ) async {
    final token = _token().trim();
    if (token.isEmpty) {
      return const ScrobbleResult(
        ScrobbleOutcome.unauthorized,
        message: 'No ListenBrainz token',
      );
    }
    final body = jsonEncode({'listen_type': listenType, 'payload': payload});
    try {
      final response = await _client.post(
        _endpoint,
        headers: {
          'Authorization': 'Token $token',
          'Content-Type': 'application/json',
        },
        body: body,
      );
      return _interpret(response);
    } catch (error) {
      return ScrobbleResult(ScrobbleOutcome.retry, message: '$error');
    }
  }

  /// ListenBrainz answers 200 with `{"status":"ok"}` on success and carries the
  /// reason in `error` otherwise. 401 means the token was revoked, which no
  /// retry can fix.
  ScrobbleResult _interpret(http.Response response) {
    final code = response.statusCode;
    Map<String, dynamic> decoded = const {};
    try {
      final raw = jsonDecode(response.body);
      if (raw is Map<String, dynamic>) decoded = raw;
    } catch (_) {
      // A proxy or captive portal answered with HTML; the status code is all
      // there is to go on.
    }
    final error = '${decoded['error'] ?? ''}'.trim();

    if (code == 200 && '${decoded['status'] ?? 'ok'}' != 'error') {
      return const ScrobbleResult.ok();
    }
    if (code == 401 || code == 403) {
      return ScrobbleResult(
        ScrobbleOutcome.unauthorized,
        message: error.isEmpty ? 'Token rejected' : error,
      );
    }
    if (code == 429 || code >= 500) {
      return ScrobbleResult(
        ScrobbleOutcome.retry,
        message: error.isEmpty ? 'HTTP $code' : error,
      );
    }
    // 400 is a malformed listen. Sending it again would fail identically.
    return ScrobbleResult(
      ScrobbleOutcome.ignored,
      message: error.isEmpty ? 'HTTP $code' : error,
    );
  }
}
