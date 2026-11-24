import 'package:aria/models/song.dart';
import 'package:aria/services/listen_stats.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _song(
  String id, {
  String artist = 'Aria',
  String album = 'First Light',
  String image = 'https://img/a.jpg',
}) => Song(
  id: id,
  title: 'Track $id',
  artist: artist,
  album: album,
  imageUrl: image,
  duration: const Duration(minutes: 3),
);

/// Feeds [seconds] of playback in one-second steps, the way the player reports
/// position during normal listening. The tick at [from] only establishes the
/// track's starting position, exactly as the first tick of a real track does.
void _listen(
  ListenStats stats,
  Song song, {
  required int seconds,
  int from = 0,
}) {
  var position = Duration(seconds: from);
  stats.recordTick(song, position, playing: true);
  for (var i = 0; i < seconds; i++) {
    position += const Duration(seconds: 1);
    stats.recordTick(song, position, playing: true);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('counting', () {
    test('a short skip is not a play', () {
      final stats = ListenStats();
      _listen(stats, _song('a'), seconds: 5);

      expect(stats.plays, 0);
      expect(stats.totalListened, const Duration(seconds: 5));
    });

    test('time is counted from the first second, the play later', () {
      final stats = ListenStats();
      final song = _song('a');

      _listen(stats, song, seconds: 10);
      expect(stats.totalListened, const Duration(seconds: 10));
      expect(stats.plays, 0);

      _listen(stats, song, seconds: 15, from: 10);
      expect(stats.totalListened, const Duration(seconds: 25));
      expect(stats.plays, 1);
    });

    test('a play is credited once per track, not once per tick', () {
      final stats = ListenStats();
      _listen(stats, _song('a'), seconds: 180);

      expect(stats.plays, 1);
      expect(stats.topSongs().single.plays, 1);
      expect(stats.topArtists().single.plays, 1);
    });

    test('a paused player earns nothing', () {
      final stats = ListenStats();
      final song = _song('a');

      // The first tick establishes the position; the second is one second of
      // real playback.
      stats.recordTick(song, const Duration(seconds: 1), playing: true);
      stats.recordTick(song, const Duration(seconds: 2), playing: true);
      for (var i = 3; i < 40; i++) {
        stats.recordTick(song, Duration(seconds: i), playing: false);
      }

      expect(stats.totalListened, const Duration(seconds: 1));
      expect(stats.plays, 0);
    });

    test('seeking forwards is not listening', () {
      final stats = ListenStats();
      final song = _song('a');

      stats.recordTick(song, const Duration(seconds: 1), playing: true);
      stats.recordTick(song, const Duration(seconds: 2), playing: true);
      stats.recordTick(song, const Duration(seconds: 3), playing: true);
      // A scrub to the middle of the track.
      stats.recordTick(song, const Duration(seconds: 90), playing: true);
      stats.recordTick(song, const Duration(seconds: 91), playing: true);

      expect(stats.totalListened, const Duration(seconds: 3));
      expect(stats.plays, 0);
    });

    test('the first tick of a track only establishes its position', () {
      final stats = ListenStats();
      final song = _song('a');

      // A track that starts mid-way, as a resumed queue does.
      stats.recordTick(song, const Duration(seconds: 60), playing: true);
      expect(stats.totalListened, Duration.zero);

      stats.recordTick(song, const Duration(seconds: 61), playing: true);
      expect(stats.totalListened, const Duration(seconds: 1));
    });
  });

  group('ranking', () {
    test('artists and albums are ordered by time, songs by time', () {
      final stats = ListenStats();
      final first = _song('a', artist: 'Nadia', album: 'First Light');
      final second = _song('b', artist: 'Rune', album: 'Nightfall');

      _listen(stats, first, seconds: 30);
      _listen(stats, second, seconds: 60);
      _listen(stats, first, seconds: 20, from: 30);

      expect(stats.topArtists().first.name, 'Rune');
      expect(stats.topArtists().last.name, 'Nadia');
      expect(stats.topSongs().first.song.id, 'b');
      expect(stats.topAlbums().first.title, 'Nightfall');

      expect(stats.topSongs().first.listened, const Duration(seconds: 60));
      // Two separate sessions on the first track, one on the second.
      expect(stats.plays, 3);
      expect(countLabel(stats.plays), '3');
    });

    test('a limit is honoured and image is remembered', () {
      final stats = ListenStats();
      for (var i = 0; i < 8; i++) {
        _listen(stats, _song('s$i', artist: 'Artist $i'), seconds: 5 + i);
      }

      expect(stats.topSongs(3), hasLength(3));
      expect(stats.topArtists(2), hasLength(2));
      expect(stats.topSongs(3).first.song.title, 'Track s7');
      expect(stats.topSongs().first.song.imageUrl, 'https://img/a.jpg');
    });
  });

  group('days and streaks', () {
    test('a fixed clock advances the day boundary', () {
      var now = DateTime(2026, 3, 1, 9);
      final stats = ListenStats(clock: () => now);
      final song = _song('a');

      _listen(stats, song, seconds: 20);
      expect(stats.listenedToday, const Duration(seconds: 20));
      expect(stats.playsToday, 1);

      now = DateTime(2026, 3, 2, 9);
      expect(stats.listenedToday, Duration.zero);
      expect(stats.playsToday, 0);
      expect(stats.totalListened, const Duration(seconds: 20));

      _listen(stats, song, seconds: 20, from: 20);
      expect(stats.currentStreak, 2);
      expect(stats.daysListened, 2);
    });

    test('a missed day breaks the streak', () {
      var now = DateTime(2026, 3, 1, 9);
      final stats = ListenStats(clock: () => now);
      final song = _song('a');

      _listen(stats, song, seconds: 10);
      now = DateTime(2026, 3, 3, 9);
      _listen(stats, song, seconds: 10, from: 10);

      // Nothing on 2 March, so only today counts.
      expect(stats.currentStreak, 1);
      expect(stats.daysListened, 2);
    });

    test('the week chart fills quiet days with zeroes', () {
      final now = DateTime(2026, 3, 8, 12);
      final stats = ListenStats(clock: () => now);
      _listen(stats, _song('a'), seconds: 40);

      final week = stats.recentDays(7);
      expect(week, hasLength(7));
      expect(week.last.day, DateTime(2026, 3, 8));
      expect(week.last.listened, const Duration(seconds: 40));
      expect(week.first.listened, Duration.zero);
      expect(stats.busiestDay?.listened, const Duration(seconds: 40));
    });

    test('no history means no busiest day', () {
      expect(ListenStats().busiestDay, isNull);
    });
  });

  group('persistence', () {
    test('a snapshot survives a round trip', () async {
      final prefs = await SharedPreferences.getInstance();
      final stats = ListenStats(prefs: prefs);
      final song = _song('a');

      _listen(stats, song, seconds: 30);
      await stats.load();

      final reloaded = ListenStats(prefs: prefs);
      // load() reads what the first store wrote on dispose.
      stats.dispose();

      await reloaded.load();
      expect(reloaded.plays, 1);
      expect(reloaded.totalListened, const Duration(seconds: 30));
      expect(reloaded.topSongs().single.song.title, 'Track a');
      expect(reloaded.topArtists().single.name, 'Aria');
      expect(reloaded.isLoaded, isTrue);
      reloaded.dispose();
    });

    test('unreadable data is ignored rather than thrown', () async {
      SharedPreferences.setMockInitialValues({'aria.stats.v1': '{not json'});
      final stats = ListenStats();
      await stats.load();

      expect(stats.hasHistory, isFalse);
      expect(stats.isLoaded, isTrue);
    });

    test('clearing empties the store and the disk', () async {
      final prefs = await SharedPreferences.getInstance();
      final stats = ListenStats(prefs: prefs);
      _listen(stats, _song('a'), seconds: 30);

      await stats.clear();

      expect(stats.hasHistory, isFalse);
      expect(stats.plays, 0);
      expect(stats.topSongs(), isEmpty);
      expect(prefs.getString('aria.stats.v1'), isNull);
    });
  });

  group('labels', () {
    test('time reads naturally at every scale', () {
      expect(listeningLabel(Duration.zero), '0 min');
      expect(listeningLabel(const Duration(seconds: 30)), 'Under a minute');
      expect(listeningLabel(const Duration(minutes: 47)), '47 min');
      expect(listeningLabel(const Duration(minutes: 60)), '1 hr');
      expect(
        listeningLabel(const Duration(hours: 3, minutes: 12)),
        '3 hr 12 min',
      );
      expect(listeningLabel(const Duration(hours: 30)), '1 d 6 hr');
    });

    test('counts get thousands separators', () {
      expect(countLabel(0), '0');
      expect(countLabel(999), '999');
      expect(countLabel(1284), '1,284');
      expect(countLabel(1234567), '1,234,567');
    });
  });
}
