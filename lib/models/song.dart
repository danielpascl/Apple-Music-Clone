class Song {
  const Song({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.imageUrl,
    required this.duration,
    this.streamUrl,
    this.albumId = '',
    this.artistId = '',
    this.year = '',
    this.isExplicit = false,
  });

  final String id;
  final String title;
  final String artist;
  final String album;
  final String imageUrl;
  final Duration duration;
  final String? streamUrl;
  final String albumId;
  final String artistId;
  final String year;
  final bool isExplicit;

  Song copyWith({
    String? streamUrl,
    String? title,
    String? artist,
    String? album,
    String? imageUrl,
    String? albumId,
    String? artistId,
  }) => Song(
    id: id,
    title: title ?? this.title,
    artist: artist ?? this.artist,
    album: album ?? this.album,
    imageUrl: imageUrl ?? this.imageUrl,
    duration: duration,
    streamUrl: streamUrl ?? this.streamUrl,
    albumId: albumId ?? this.albumId,
    artistId: artistId ?? this.artistId,
    year: year,
    isExplicit: isExplicit,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'artist': artist,
    'album': album,
    'image': imageUrl,
    'duration': duration.inSeconds,
    'albumId': albumId,
    'artistId': artistId,
    'year': year,
    'explicit': isExplicit,
    if (streamUrl != null) 'stream': streamUrl,
  };

  factory Song.fromJson(Map<String, dynamic> json) => Song(
    id: json['id'] as String,
    title: json['title'] as String? ?? '',
    artist: json['artist'] as String? ?? '',
    album: json['album'] as String? ?? '',
    imageUrl: json['image'] as String? ?? '',
    duration: Duration(seconds: (json['duration'] as num?)?.toInt() ?? 0),
    albumId: json['albumId'] as String? ?? '',
    artistId: json['artistId'] as String? ?? '',
    year: json['year'] as String? ?? '',
    isExplicit: json['explicit'] as bool? ?? false,
    streamUrl: json['stream'] as String?,
  );

  @override
  bool operator ==(Object other) => other is Song && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
