import 'song.dart';

enum CollectionKind { album, playlist, chart, station, video }

class Collection {
  const Collection({
    required this.id,
    required this.title,
    this.subtitle = '',
    this.imageUrl = '',
    this.kind = CollectionKind.playlist,
    this.songCount = 0,
    this.songs = const [],
    this.year = '',
    this.query = '',
    this.about = '',
  });

  final String id;
  final String title;
  final String subtitle;
  final String imageUrl;
  final CollectionKind kind;
  final int songCount;
  final List<Song> songs;
  final String year;

  /// Seed used to build a station. Falls back to [title] when empty.
  final String query;

  /// Short blurb shown on the preview page, when the source publishes one.
  final String about;

  bool get isAlbum => kind == CollectionKind.album;

  /// Seed query used to build a station on the fly.
  String get stationQuery => query.isNotEmpty ? query : title;

  /// Total running time of [songs], or null when no row carries a duration.
  Duration? get totalDuration {
    var seconds = 0;
    for (final song in songs) {
      if (song.duration.inSeconds > 0) seconds += song.duration.inSeconds;
    }
    return seconds > 0 ? Duration(seconds: seconds) : null;
  }

  Collection withSongs(List<Song> value) => Collection(
    id: id,
    title: title,
    subtitle: subtitle,
    imageUrl: imageUrl,
    kind: kind,
    songCount: value.isEmpty ? songCount : value.length,
    songs: value,
    year: year,
    query: query,
    about: about,
  );

  /// Copies the collection with a new id/title/artwork, used when a stored
  /// album has to be refreshed after its tracks change.
  Collection copyWith({
    String? title,
    String? subtitle,
    String? imageUrl,
    int? songCount,
    List<Song>? songs,
  }) => Collection(
    id: id,
    title: title ?? this.title,
    subtitle: subtitle ?? this.subtitle,
    imageUrl: imageUrl ?? this.imageUrl,
    kind: kind,
    songCount: songCount ?? this.songCount,
    songs: songs ?? this.songs,
    year: year,
    query: query,
    about: about,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'subtitle': subtitle,
    'image': imageUrl,
    'kind': kind.name,
    'songCount': songCount,
    'songs': songs.map((s) => s.toJson()).toList(),
    'year': year,
    'query': query,
    'about': about,
  };

  static Collection fromJson(Map<String, dynamic> json) {
    final rawKind = json['kind'];
    return Collection(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? '',
      subtitle: json['subtitle'] as String? ?? '',
      imageUrl: json['image'] as String? ?? '',
      kind: CollectionKind.values.firstWhere(
        (k) => k.name == rawKind,
        orElse: () => CollectionKind.playlist,
      ),
      songCount: (json['songCount'] as num?)?.toInt() ?? 0,
      songs:
          (json['songs'] as List?)
              ?.whereType<Map>()
              .map((e) => Song.fromJson(Map<String, dynamic>.from(e)))
              .toList() ??
          const [],
      year: json['year'] as String? ?? '',
      query: json['query'] as String? ?? '',
      about: json['about'] as String? ?? '',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Collection && other.id == id && other.kind == kind;

  @override
  int get hashCode => Object.hash(id, kind);
}
