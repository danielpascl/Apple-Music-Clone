import 'collection.dart';
import 'song.dart';

class Artist {
  const Artist({
    required this.id,
    required this.name,
    this.imageUrl = '',
    this.bannerUrl = '',
    this.subtitle = '',
    this.subscriberText = '',
    this.monthlyListeners = '',
  });

  final String id;
  final String name;

  /// Square crop, used for the circular avatar.
  final String imageUrl;

  /// 16:9 crop used as the hero banner. Empty when the channel has no banner.
  final String bannerUrl;

  final String subtitle;

  /// Counts arrive already formatted and localised ("63,5 jt subscriber"), so
  /// they are kept as text rather than parsed into numbers.
  final String subscriberText;
  final String monthlyListeners;

  @override
  bool operator ==(Object other) => other is Artist && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

class ArtistPage {
  const ArtistPage({
    required this.artist,
    this.bio = '',
    this.viewsText = '',
    this.sections = const [],
    this.radioPlaylistId = '',
  });

  final Artist artist;
  final String bio;

  /// Total view count of the channel ("47.429.460.395x ditonton").
  final String viewsText;

  /// Shelves in the order YouTube Music returned them. Titles stay localised,
  /// so the screen never has to match English keywords.
  final List<ArtistSection> sections;

  /// `RDEM…` playlist that powers the artist radio.
  final String radioPlaylistId;

  /// Songs from the "Top songs" shelf; doubles as the page's default queue.
  List<Song> get topSongs {
    for (final section in sections) {
      if (section.songs.isNotEmpty) return section.songs;
    }
    return const [];
  }

  ArtistSection? get topSongsSection {
    for (final section in sections) {
      if (section.songs.isNotEmpty) return section;
    }
    return null;
  }

  /// Every song the page can play without another request, in shelf order.
  List<Song> get playableSongs {
    final out = <Song>[];
    final seen = <String>{};
    for (final section in sections) {
      for (final song in [...section.songs, ...section.videos]) {
        if (seen.add(song.id)) out.add(song);
      }
    }
    return out;
  }

  bool get isEmpty => sections.every((s) => s.isEmpty) && bio.isEmpty;
}

/// One horizontal shelf on an artist page.
///
/// A shelf holds exactly one kind of thing — tracks, videos, albums/playlists
/// or related artists — so the screen can pick a renderer without inspecting
/// the payload again.
class ArtistSection {
  const ArtistSection({
    required this.title,
    this.collections = const [],
    this.songs = const [],
    this.videos = const [],
    this.artists = const [],
    this.seeAllId = '',
    this.seeAllParams = '',
  });

  final String title;
  final List<Collection> collections;
  final List<Song> songs;
  final List<Song> videos;
  final List<Artist> artists;

  /// Browse id behind "Show all". Empty when the shelf has no more-content
  /// button, or when its route is not one Aria can follow.
  final String seeAllId;
  final String seeAllParams;

  bool get isEmpty =>
      collections.isEmpty && songs.isEmpty && videos.isEmpty && artists.isEmpty;

  bool get hasSeeAll => seeAllId.isNotEmpty;
}
