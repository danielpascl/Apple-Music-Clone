import 'collection.dart';
import 'song.dart';

/// A single episode of a podcast.
///
/// The episode itself is a [Song] because it plays, downloads and queues like
/// one; [date] and [description] are the extra fields the podcast rows show.
class PodcastEpisode {
  const PodcastEpisode({
    required this.song,
    this.date = '',
    this.description = '',
  });

  final Song song;

  /// Publish date as the catalogue prints it ("Nov 15").
  final String date;

  final String description;

  PodcastEpisode withShow(String show) => PodcastEpisode(
    song: song.copyWith(artist: show),
    date: date,
    description: description,
  );
}

/// A podcast series (`MPSPPL…`).
class PodcastShow {
  const PodcastShow({
    required this.id,
    required this.title,
    this.author = '',
    this.description = '',
    this.imageUrl = '',
    this.episodes = const [],
  });

  final String id;
  final String title;

  /// The channel that publishes the show.
  final String author;
  final String description;
  final String imageUrl;
  final List<PodcastEpisode> episodes;

  String get displayAuthor => author.isNotEmpty ? author : title;
}

/// A podcast channel (`UC…`): the profile that publishes one or more shows.
class PodcastChannel {
  const PodcastChannel({
    required this.id,
    required this.name,
    this.avatarUrl = '',
    this.bannerUrl = '',
    this.subscribers = '',
    this.episodes = const [],
    this.shows = const [],
    this.playlists = const [],
  });

  final String id;
  final String name;
  final String avatarUrl;

  /// Wide 16:9 artwork shown behind the profile.
  final String bannerUrl;

  /// Human-readable subscriber count ("14K"); empty when unpublished.
  final String subscribers;
  final List<PodcastEpisode> episodes;
  final List<Collection> shows;
  final List<Collection> playlists;

  bool get isEmpty =>
      episodes.isEmpty && shows.isEmpty && playlists.isEmpty && name.isEmpty;
}
