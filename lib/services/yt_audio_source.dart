import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

import '../models/song.dart';
import 'yt_music_api.dart';

/// The media-session metadata for [song].
///
/// Shared by the streaming and the offline source so a track looks the same
/// whether or not it is cached, and by [AriaAudioHandler] when it publishes the
/// queue to the notification, the lock screen and Android Auto.
MediaItem mediaItemFor(Song song) => MediaItem(
  id: song.id,
  title: song.title,
  artist: song.artist.isEmpty ? null : song.artist,
  album: song.album.isEmpty ? null : song.album,
  duration: song.duration > Duration.zero ? song.duration : null,
  artUri: Uri.tryParse(song.imageUrl),
  extras: {
    if (song.albumId.isNotEmpty) 'albumId': song.albumId,
    if (song.artistId.isNotEmpty) 'artistId': song.artistId,
  },
);

/// An [AudioSource] that resolves its stream URL only when the player actually
/// asks for bytes.
///
/// Two reasons this matters:
///  * a 100-track queue would otherwise cost 100 InnerTube round-trips up
///    front, and
///  * the URLs YouTube hands out are signed and expire, so resolving early
///    means a track played 40 minutes later can already be dead.
///
/// Each instance carries a [MediaItem] tag so the media session has the
/// track's metadata in hand the moment the player starts on it.
class YtAudioSource extends StreamAudioSource {
  YtAudioSource({required this.song, required YtMusicApi api})
    : _api = api,
      super(tag: mediaItemFor(song));

  /// googlevideo serves the whole file in a single ranged response now that
  /// playback goes through the visionOS client, so one pass is enough.
  final Song song;
  final YtMusicApi _api;

  int? _totalLength;
  String? _contentType;
  String? _url;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final total = await _length();
    final from = start == null ? 0 : (start < total ? start : total);
    final to = end == null || end > total ? total : end;

    return StreamAudioResponse(
      rangeRequestsSupported: true,
      sourceLength: start != null ? total : null,
      contentLength: to - from,
      offset: start,
      contentType: _contentType ?? 'audio/mp4',
      stream: _serve(from, to),
    );
  }

  Future<String> _streamUrl({bool force = false}) async {
    if (!force && _url != null) return _url!;
    final url = await _api.streamUrl(song, force: force);
    if (url == null || url.isEmpty) {
      throw Exception('No stream available for ${song.id}');
    }
    _url = url;
    return url;
  }

  /// Learns the exact byte length with a one-byte ranged request.
  ///
  /// Every later request needs it: the CDN answers 403 to a range whose end
  /// runs past the file, so the length has to be known before guessing.
  Future<int> _length() async {
    final cached = _totalLength;
    if (cached != null) return cached;

    for (var attempt = 0; attempt < 2; attempt++) {
      final client = _newClient();
      try {
        final response = await _send(client, await _streamUrl(), 0, 1);
        final total = _totalFrom(
          response.headers.value(HttpHeaders.contentRangeHeader),
          response.headers.contentLength,
        );
        _contentType ??= response.headers.contentType?.mimeType;
        await response.drain<void>();
        if (total != null && total > 0) return _totalLength = total;
        throw HttpException(
          'Unknown length for ${song.id}',
          uri: Uri.parse(_url!),
        );
      } on HttpException catch (e) {
        final expired = e.message.contains('403');
        if (!expired || attempt == 1) rethrow;
        _url = null;
      } finally {
        client.close(force: true);
      }
    }
    throw Exception('No stream available for ${song.id}');
  }

  HttpClient _newClient() => HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..idleTimeout = const Duration(seconds: 20);

  /// Opens `bytes=from-(to-1)` and validates the status code.
  Future<HttpClientResponse> _send(
    HttpClient client,
    String url,
    int from,
    int to,
  ) async {
    final uri = Uri.parse(url);
    final request = await client.getUrl(uri);
    request.headers.set(HttpHeaders.userAgentHeader, 'Aria/1.0');
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=$from-${to - 1}');
    final response = await request.close();

    if (response.statusCode != HttpStatus.ok &&
        response.statusCode != HttpStatus.partialContent) {
      await response.drain<void>();
      throw HttpException(
        'HTTP ${response.statusCode} for ${song.id}',
        uri: uri,
      );
    }
    _contentType ??= response.headers.contentType?.mimeType;
    return response;
  }

  /// Streams `from`..`to` (exclusive) in one pass, refreshing the signed URL
  /// once if the CDN reports it as expired.
  Stream<List<int>> _serve(int from, int to) async* {
    var position = from;
    var refreshed = false;

    while (position < to) {
      final client = _newClient();
      var received = 0;
      final url = await _streamUrl();
      try {
        final response = await _send(client, url, position, to);
        await for (final data in response) {
          received += data.length;
          yield data;
        }
      } on HttpException catch (e) {
        // The signed URL can expire or be invalidated mid-track; a fresh
        // resolve gets a new one, and the retry resumes from the same byte.
        if (refreshed ||
            (!e.message.contains('403') &&
                !e.message.contains('410') &&
                !e.message.contains('404'))) {
          rethrow;
        }
        refreshed = true;
        _url = null;
        continue;
      } finally {
        client.close(force: true);
      }

      if (received == 0) return;
      position += received;
    }
  }

  /// `Content-Range: bytes 0-0/3470720` → 3470720.
  static int? _totalFrom(String? contentRange, int? contentLength) {
    if (contentRange != null) {
      final slash = contentRange.lastIndexOf('/');
      if (slash >= 0) {
        final value = int.tryParse(contentRange.substring(slash + 1).trim());
        if (value != null && value > 0) return value;
      }
    }
    return contentLength != null && contentLength > 1 ? contentLength : null;
  }
}
