import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/song.dart';

/// A track has to be heard for this long before it counts as a play, so tapping
/// through a playlist does not inflate the numbers.
const playCreditThreshold = Duration(seconds: 20);

/// The largest gap between two reported positions that is still treated as real
/// listening. Anything bigger came from a seek or a stalled background timer.
const _maxTickGap = Duration(seconds: 2);

/// An artist's share of the listening history.
class ArtistStat {
  const ArtistStat({
    required this.name,
    required this.plays,
    required this.listened,
    this.imageUrl = '',
  });

  final String name;
  final int plays;
  final Duration listened;
  final String imageUrl;

  ArtistStat copyWith({int? plays, Duration? listened, String? imageUrl}) =>
      ArtistStat(
        name: name,
        plays: plays ?? this.plays,
        listened: listened ?? this.listened,
        imageUrl: imageUrl ?? this.imageUrl,
      );
}

/// An album's share of the listening history.
class AlbumStat {
  const AlbumStat({
    required this.title,
    required this.artist,
    required this.plays,
    required this.listened,
    this.imageUrl = '',
  });

  final String title;
  final String artist;
  final int plays;
  final Duration listened;
  final String imageUrl;

  AlbumStat copyWith({int? plays, Duration? listened, String? imageUrl}) =>
      AlbumStat(
        title: title,
        artist: artist,
        plays: plays ?? this.plays,
        listened: listened ?? this.listened,
        imageUrl: imageUrl ?? this.imageUrl,
      );
}

/// A track's share of the listening history, with enough of the song kept to
/// play it again straight from the stats screen.
class SongStat {
  const SongStat({
    required this.song,
    required this.plays,
    required this.listened,
  });

  final Song song;
  final int plays;
  final Duration listened;

  SongStat copyWith({int? plays, Duration? listened}) => SongStat(
    song: song,
    plays: plays ?? this.plays,
    listened: listened ?? this.listened,
  );
}

/// One day on the listening chart.
class DayStat {
  const DayStat({
    required this.day,
    required this.listened,
    required this.plays,
  });

  /// Midnight of the day this entry covers.
  final DateTime day;
  final Duration listened;
  final int plays;
}

/// Counts what actually got played.
///
/// [recordTick] is fed the player's position, so the history is derived from
/// time really spent in a track: a seek, a pause, a skip or a stalled timer
/// cannot be mistaken for listening. [attach] wires that up to a live player.
class ListenStats extends ChangeNotifier {
  ListenStats({SharedPreferences? prefs, DateTime Function()? clock})
    : _prefs = prefs,
      _clock = clock ?? DateTime.now;

  static const _key = 'aria.stats.v1';
  static const _maxSongs = 150;
  static const _maxArtists = 150;
  static const _maxDays = 400;

  final DateTime Function() _clock;
  SharedPreferences? _prefs;

  /// Called once per listen, at the moment it is credited.
  ///
  /// Kept as a plain callback rather than a stream: there is exactly one
  /// listener (scrobbling) and it must not be able to slow the tick down.
  void Function(Song song)? onCredit;

  Listenable? _player;
  bool _loaded = false;

  int _plays = 0;
  int _listenedMs = 0;
  final _artists = <String, ArtistStat>{};
  final _albums = <String, AlbumStat>{};
  final _songs = <String, SongStat>{};
  final _days = <String, _DayTotals>{};

  /// The song whose ticks are currently being counted.
  String? _songId;
  Duration _lastPosition = Duration.zero;
  int _sessionMs = 0;
  bool _credited = false;

  Timer? _notifyTimer;
  Timer? _saveTimer;

  bool get isLoaded => _loaded;
  bool get hasHistory => _plays > 0 || _listenedMs > 0;

  /// Tracks that passed [playCreditThreshold].
  int get plays => _plays;

  Duration get totalListened => Duration(milliseconds: _listenedMs);

  /// Plays on the current calendar day.
  int get playsToday => _totalFor(_dayKey(_clock())).plays;

  /// Time listened on the current calendar day.
  Duration get listenedToday =>
      Duration(milliseconds: _totalFor(_dayKey(_clock())).ms);

  /// Minutes rounded to the nearest whole one, for display.
  int get totalMinutes => (_listenedMs / 60000).round();

  /// Number of distinct days with any listening at all.
  int get daysListened => _days.values.where((d) => d.ms > 0).length;

  /// Consecutive days with listening, ending today. Today not having started
  /// yet does not break the streak — it is still morning for someone.
  int get currentStreak {
    final now = _clock();
    var day = DateTime(now.year, now.month, now.day);
    if (_totalFor(_dayKey(day)).ms == 0) {
      day = day.subtract(const Duration(days: 1));
    }
    var streak = 0;
    while (_totalFor(_dayKey(day)).ms > 0) {
      streak++;
      day = day.subtract(const Duration(days: 1));
    }
    return streak;
  }

  List<ArtistStat> topArtists([int limit = 5]) => _ranked(
    _artists.values,
    (s) => s.listened,
    (s) => s.plays,
  ).take(limit).toList();

  List<AlbumStat> topAlbums([int limit = 5]) => _ranked(
    _albums.values,
    (s) => s.listened,
    (s) => s.plays,
  ).take(limit).toList();

  List<SongStat> topSongs([int limit = 5]) => _ranked(
    _songs.values,
    (s) => s.listened,
    (s) => s.plays,
  ).take(limit).toList();

  static List<T> _ranked<T>(
    Iterable<T> items,
    Duration Function(T) time,
    int Function(T) plays,
  ) {
    final list = items.toList()
      ..sort((a, b) {
        final byTime = time(b).compareTo(time(a));
        return byTime != 0 ? byTime : plays(b).compareTo(plays(a));
      });
    return list;
  }

  /// The last [count] days, oldest first, with quiet days filled in as zeroes so
  /// a bar chart keeps an even spacing.
  List<DayStat> recentDays([int count = 7]) {
    final now = _clock();
    final today = DateTime(now.year, now.month, now.day);
    return [
      for (var back = count - 1; back >= 0; back--)
        _dayStat(today.subtract(Duration(days: back))),
    ];
  }

  DayStat _dayStat(DateTime day) {
    final totals = _totalFor(_dayKey(day));
    return DayStat(
      day: day,
      listened: Duration(milliseconds: totals.ms),
      plays: totals.plays,
    );
  }

  /// The day with the most listening, or null before anything has been played.
  DayStat? get busiestDay {
    String? bestKey;
    _DayTotals? best;
    _days.forEach((key, totals) {
      if (totals.ms == 0) return;
      if (best == null || totals.ms > best!.ms) {
        best = totals;
        bestKey = key;
      }
    });
    if (best == null || bestKey == null) return null;
    final day = DateTime.tryParse(bestKey!);
    return day == null
        ? null
        : DayStat(
            day: day,
            listened: Duration(milliseconds: best!.ms),
            plays: best!.plays,
          );
  }

  // ---------------------------------------------------------------------------
  // Recording
  // ---------------------------------------------------------------------------

  /// Reports the player's position. [playing] must be false while paused so a
  /// stationary position is not counted as time.
  ///
  /// Returns true when this tick completed a listen, which the UI can use to
  /// show a milestone.
  bool recordTick(Song song, Duration position, {required bool playing}) {
    if (song.id != _songId) {
      _songId = song.id;
      _lastPosition = position;
      _sessionMs = 0;
      _credited = false;
      return false;
    }

    final delta = position - _lastPosition;
    _lastPosition = position;

    if (!playing) return false;
    if (delta <= Duration.zero) return false;
    if (delta > _maxTickGap) return false;

    return _accumulate(song, delta);
  }

  bool _accumulate(Song song, Duration delta) {
    final ms = delta.inMilliseconds;
    if (ms <= 0) return false;

    _listenedMs += ms;
    _sessionMs += ms;

    final artist = song.artist.trim();
    if (artist.isNotEmpty) {
      final existing = _artists[artist];
      _artists[artist] = existing == null
          ? ArtistStat(
              name: artist,
              plays: 0,
              listened: delta,
              imageUrl: song.imageUrl,
            )
          : existing.copyWith(
              listened: existing.listened + delta,
              imageUrl: existing.imageUrl.isEmpty ? song.imageUrl : null,
            );
    }

    final album = song.album.trim();
    if (album.isNotEmpty) {
      final existing = _albums[album];
      _albums[album] = existing == null
          ? AlbumStat(
              title: album,
              artist: artist,
              plays: 0,
              listened: delta,
              imageUrl: song.imageUrl,
            )
          : existing.copyWith(
              listened: existing.listened + delta,
              imageUrl: existing.imageUrl.isEmpty ? song.imageUrl : null,
            );
    }

    final existingSong = _songs[song.id];
    _songs[song.id] = existingSong == null
        ? SongStat(song: song, plays: 0, listened: delta)
        : existingSong.copyWith(listened: existingSong.listened + delta);

    _addToDay(ms: ms, plays: 0);

    var credited = false;
    if (!_credited && _sessionMs >= playCreditThreshold.inMilliseconds) {
      _credited = true;
      _credit(song);
      credited = true;
      onCredit?.call(song);
    }

    _prune();
    _scheduleSave();
    _scheduleNotify();
    return credited;
  }

  void _credit(Song song) {
    _plays++;
    final artist = song.artist.trim();
    final existingArtist = _artists[artist];
    if (existingArtist != null) {
      _artists[artist] = existingArtist.copyWith(
        plays: existingArtist.plays + 1,
      );
    }
    final album = song.album.trim();
    final existingAlbum = _albums[album];
    if (existingAlbum != null) {
      _albums[album] = existingAlbum.copyWith(plays: existingAlbum.plays + 1);
    }
    final existingSong = _songs[song.id];
    if (existingSong != null) {
      _songs[song.id] = existingSong.copyWith(plays: existingSong.plays + 1);
    }
    _addToDay(ms: 0, plays: 1);
  }

  void _addToDay({required int ms, required int plays}) {
    final key = _dayKey(_clock());
    final day = _days[key] ?? const _DayTotals(0, 0);
    _days[key] = _DayTotals(day.ms + ms, day.plays + plays);
  }

  void _prune() {
    _trimMap(_songs, _maxSongs);
    _trimMap(_artists, _maxArtists);
    if (_days.length > _maxDays) {
      final keys = _days.keys.toList()..sort();
      for (final key in keys.take(_days.length - _maxDays)) {
        _days.remove(key);
      }
    }
  }

  /// Drops the least-listened entries, keeping the strongest history.
  void _trimMap<T>(Map<String, T> map, int max) {
    if (map.length <= max) return;
    final ordered = map.entries.toList()
      ..sort((a, b) => _listenedOf(a.value).compareTo(_listenedOf(b.value)));
    for (final entry in ordered.take(map.length - max)) {
      map.remove(entry.key);
    }
  }

  static Duration _listenedOf(Object? value) => switch (value) {
    SongStat s => s.listened,
    ArtistStat s => s.listened,
    AlbumStat s => s.listened,
    _ => Duration.zero,
  };

  /// Starts counting from [player]'s notifications.
  ///
  /// The player is typed loosely so this file does not have to import the audio
  /// controller; [position] and [current] are read through the callbacks.
  void attach({
    required Listenable player,
    required Song? Function() current,
    required Duration Function() position,
    required bool Function() playing,
  }) {
    if (identical(_player, player)) return;
    detach();
    _player = player;
    _current = current;
    _positionOf = position;
    _playing = playing;
    _songId = null;
    _lastPosition = Duration.zero;
    _sessionMs = 0;
    _credited = false;
    player.addListener(_onPlayerChanged);
    _onPlayerChanged();
  }

  Song? Function()? _current;
  Duration Function()? _positionOf;
  bool Function()? _playing;

  void _onPlayerChanged() {
    final song = _current?.call();
    final position = _positionOf?.call();
    if (song == null || position == null) {
      _songId = null;
      _lastPosition = Duration.zero;
      return;
    }
    recordTick(song, position, playing: _playing?.call() ?? false);
  }

  void detach() {
    _player?.removeListener(_onPlayerChanged);
    _player = null;
    _current = null;
    _positionOf = null;
    _playing = null;
    _songId = null;
    _sessionMs = 0;
    _credited = false;
    _flush();
  }

  // ---------------------------------------------------------------------------
  // Persistence
  // ---------------------------------------------------------------------------

  Future<void> load() async {
    _prefs ??= await SharedPreferences.getInstance();
    final raw = _prefs?.getString(_key);
    if (raw != null && raw.isNotEmpty) {
      try {
        final data = jsonDecode(raw);
        if (data is Map) _read(Map<String, dynamic>.from(data));
      } catch (e) {
        debugPrint('Aria: could not read listening history: $e');
      }
    }
    _loaded = true;
    notifyListeners();
  }

  void _read(Map<String, dynamic> data) {
    _plays = (data['plays'] as num?)?.toInt() ?? 0;
    _listenedMs = (data['ms'] as num?)?.toInt() ?? 0;

    _artists
      ..clear()
      ..addAll(_readArtists(data['artists']));
    _albums
      ..clear()
      ..addAll(_readAlbums(data['albums']));
    _songs
      ..clear()
      ..addAll(_readSongs(data['songs']));
    _days
      ..clear()
      ..addAll(_readDays(data['days']));
  }

  static Map<String, ArtistStat> _readArtists(Object? raw) {
    final out = <String, ArtistStat>{};
    if (raw is! Map) return out;
    raw.forEach((key, value) {
      if (value is! Map) return;
      final map = Map<String, dynamic>.from(value);
      out['$key'] = ArtistStat(
        name: '$key',
        plays: (map['plays'] as num?)?.toInt() ?? 0,
        listened: Duration(milliseconds: (map['ms'] as num?)?.toInt() ?? 0),
        imageUrl: map['image'] as String? ?? '',
      );
    });
    return out;
  }

  static Map<String, AlbumStat> _readAlbums(Object? raw) {
    final out = <String, AlbumStat>{};
    if (raw is! Map) return out;
    raw.forEach((key, value) {
      if (value is! Map) return;
      final map = Map<String, dynamic>.from(value);
      out['$key'] = AlbumStat(
        title: '$key',
        artist: map['artist'] as String? ?? '',
        plays: (map['plays'] as num?)?.toInt() ?? 0,
        listened: Duration(milliseconds: (map['ms'] as num?)?.toInt() ?? 0),
        imageUrl: map['image'] as String? ?? '',
      );
    });
    return out;
  }

  static Map<String, SongStat> _readSongs(Object? raw) {
    final out = <String, SongStat>{};
    if (raw is! Map) return out;
    raw.forEach((key, value) {
      if (value is! Map) return;
      final map = Map<String, dynamic>.from(value);
      final songJson = map['song'];
      if (songJson is! Map) return;
      try {
        out['$key'] = SongStat(
          song: Song.fromJson(Map<String, dynamic>.from(songJson)),
          plays: (map['plays'] as num?)?.toInt() ?? 0,
          listened: Duration(milliseconds: (map['ms'] as num?)?.toInt() ?? 0),
        );
      } catch (_) {
        // One unreadable row should not cost the whole history.
      }
    });
    return out;
  }

  static Map<String, _DayTotals> _readDays(Object? raw) {
    final out = <String, _DayTotals>{};
    if (raw is! Map) return out;
    raw.forEach((key, value) {
      if (value is! Map) return;
      final map = Map<String, dynamic>.from(value);
      out['$key'] = _DayTotals(
        (map['ms'] as num?)?.toInt() ?? 0,
        (map['plays'] as num?)?.toInt() ?? 0,
      );
    });
    return out;
  }

  Map<String, dynamic> _snapshot() => {
    'plays': _plays,
    'ms': _listenedMs,
    'artists': {
      for (final entry in _artists.entries)
        entry.key: {
          'plays': entry.value.plays,
          'ms': entry.value.listened.inMilliseconds,
          'image': entry.value.imageUrl,
        },
    },
    'albums': {
      for (final entry in _albums.entries)
        entry.key: {
          'plays': entry.value.plays,
          'ms': entry.value.listened.inMilliseconds,
          'artist': entry.value.artist,
          'image': entry.value.imageUrl,
        },
    },
    'songs': {
      for (final entry in _songs.entries)
        entry.key: {
          'plays': entry.value.plays,
          'ms': entry.value.listened.inMilliseconds,
          'song': entry.value.song.toJson(),
        },
    },
    'days': {
      for (final entry in _days.entries)
        entry.key: {'ms': entry.value.ms, 'plays': entry.value.plays},
    },
  };

  /// Playback notifies on every position tick, so listeners are batched.
  void _scheduleNotify() {
    if (_notifyTimer?.isActive ?? false) return;
    _notifyTimer = Timer(const Duration(milliseconds: 600), () {
      _notifyTimer = null;
      notifyListeners();
    });
  }

  /// Writing on every tick would hammer the platform channel, so the history
  /// lands on disk a few seconds after the last change instead.
  void _scheduleSave() {
    if (_saveTimer?.isActive ?? false) return;
    _saveTimer = Timer(const Duration(seconds: 5), _flush);
  }

  void _flush() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _prefs?.setString(_key, jsonEncode(_snapshot()));
  }

  /// Forgets everything.
  Future<void> clear() async {
    _plays = 0;
    _listenedMs = 0;
    _artists.clear();
    _albums.clear();
    _songs.clear();
    _days.clear();
    _sessionMs = 0;
    _credited = false;
    _notifyTimer?.cancel();
    _notifyTimer = null;
    _saveTimer?.cancel();
    _saveTimer = null;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.remove(_key);
  }

  String _dayKey(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}';

  _DayTotals _totalFor(String key) => _days[key] ?? const _DayTotals(0, 0);

  @override
  void dispose() {
    _notifyTimer?.cancel();
    _notifyTimer = null;
    _flush();
    detach();
    super.dispose();
  }
}

/// Accumulated playback for one calendar day.
class _DayTotals {
  const _DayTotals(this.ms, this.plays);

  final int ms;
  final int plays;
}

/// Listening time in the compact form the app uses elsewhere: "3 hr 12 min",
/// "47 min", "Under a minute".
String listeningLabel(Duration value) {
  final minutes = value.inMinutes;
  if (minutes < 1) return value.inSeconds < 1 ? '0 min' : 'Under a minute';
  if (minutes < 60) return '$minutes min';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (hours < 24) return rest == 0 ? '$hours hr' : '$hours hr $rest min';
  final days = hours ~/ 24;
  return '$days d ${hours % 24} hr';
}

/// Integers with thousands separators, e.g. `1,284`.
String countLabel(int value) {
  final digits = value.abs().toString();
  final buffer = StringBuffer(value < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}
