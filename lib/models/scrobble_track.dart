import 'song.dart';

/// One listen, in the shape the scrobbling services want it.
///
/// Kept apart from [Song] because a scrobble is a historical fact with its own
/// timestamp, while [Song] is a catalogue row that never changes. Local imports
/// are skipped: they were never played through the account being reported to.
class ScrobbleTrack {
  const ScrobbleTrack({
    required this.artist,
    required this.title,
    required this.playedAt,
    this.album = '',
    this.albumArtist = '',
    this.duration,
  });

  final String artist;
  final String title;

  /// When playback started, which is what both services record.
  final DateTime playedAt;

  final String album;
  final String albumArtist;
  final Duration? duration;

  /// Builds a scrobble from a [Song], or null when the row could never be
  /// reported — an empty artist or title is rejected by every backend.
  static ScrobbleTrack? fromSong(Song song, {required DateTime playedAt}) {
    final artist = song.artist.trim();
    final title = song.title.trim();
    if (artist.isEmpty || title.isEmpty) return null;
    if (song.id.startsWith('local:') || song.id.startsWith('import:')) {
      return null;
    }
    return ScrobbleTrack(
      artist: artist,
      title: title,
      playedAt: playedAt,
      album: song.album.trim(),
      albumArtist: artist,
      duration: song.duration > Duration.zero ? song.duration : null,
    );
  }

  /// The closest thing to a primary key. Used to keep the retry queue from
  /// growing a duplicate every time the same listen is reported twice.
  String get key =>
      '${artist.toLowerCase()}\u0000${title.toLowerCase()}\u0000'
      '${playedAt.millisecondsSinceEpoch ~/ 1000}';

  Map<String, dynamic> toJson() => {
    'artist': artist,
    'title': title,
    'at': playedAt.millisecondsSinceEpoch,
    if (album.isNotEmpty) 'album': album,
    if (albumArtist.isNotEmpty) 'albumArtist': albumArtist,
    if (duration != null) 'duration': duration!.inSeconds,
  };

  static ScrobbleTrack? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final artist = '${raw['artist'] ?? ''}'.trim();
    final title = '${raw['title'] ?? ''}'.trim();
    final at = (raw['at'] as num?)?.toInt();
    if (artist.isEmpty || title.isEmpty || at == null) return null;
    final seconds = (raw['duration'] as num?)?.toInt();
    return ScrobbleTrack(
      artist: artist,
      title: title,
      playedAt: DateTime.fromMillisecondsSinceEpoch(at),
      album: '${raw['album'] ?? ''}',
      albumArtist: '${raw['albumArtist'] ?? ''}',
      duration: seconds == null ? null : Duration(seconds: seconds),
    );
  }
}
