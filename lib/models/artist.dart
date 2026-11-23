import 'collection.dart';
import 'song.dart';

class Artist {
  const Artist({
    required this.id,
    required this.name,
    this.imageUrl = '',
    this.subtitle = '',
    this.followers = 0,
    this.isVerified = false,
  });

  final String id;
  final String name;
  final String imageUrl;
  final String subtitle;
  final int followers;
  final bool isVerified;

  @override
  bool operator ==(Object other) => other is Artist && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

class ArtistPage {
  const ArtistPage({
    required this.artist,
    this.bio = '',
    this.topSongs = const [],
    this.albums = const [],
    this.singles = const [],
  });

  final Artist artist;
  final String bio;
  final List<Song> topSongs;
  final List<Collection> albums;
  final List<Collection> singles;

  bool get isEmpty =>
      topSongs.isEmpty && albums.isEmpty && singles.isEmpty && bio.isEmpty;
}
