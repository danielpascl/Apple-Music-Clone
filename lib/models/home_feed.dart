import 'collection.dart';
import 'song.dart';

class HomeFeed {
  const HomeFeed({
    this.trending = const [],
    this.playlists = const [],
    this.charts = const [],
    this.albums = const [],
    this.stations = const [],
    this.forYou = const [],
  });

  final List<Song> trending;
  final List<Collection> playlists;
  final List<Collection> charts;
  final List<Collection> albums;
  final List<Collection> stations;

  /// Albums from the listener's own artists. Empty until they have played or
  /// saved something, so Home looks editorial on a fresh install.
  final List<Collection> forYou;

  bool get isEmpty =>
      trending.isEmpty &&
      playlists.isEmpty &&
      charts.isEmpty &&
      albums.isEmpty &&
      stations.isEmpty &&
      forYou.isEmpty;

  /// Big artwork row shown at the top of Home.
  List<Collection> get highlights => [
    ...charts.take(2),
    ...playlists.take(4),
    ...albums.take(2),
  ];
}

class NewFeed {
  const NewFeed({
    this.albums = const [],
    this.singles = const [],
    this.charts = const [],
    this.playlists = const [],
  });

  final List<Collection> albums;
  final List<Song> singles;
  final List<Collection> charts;
  final List<Collection> playlists;

  bool get isEmpty =>
      albums.isEmpty && singles.isEmpty && charts.isEmpty && playlists.isEmpty;
}
