import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/song.dart';

/// The queue and position of the last playback session.
///
/// Written whenever the track changes and when the app leaves the foreground,
/// then replayed into the player on the next launch so the mini player is not
/// empty after a restart.
class PlaybackState {
  const PlaybackState({
    required this.queue,
    required this.order,
    required this.index,
    required this.position,
    required this.shuffle,
    required this.repeat,
    this.label,
  });

  /// Songs as they were queued, before shuffle was applied.
  final List<Song> queue;

  /// The shuffle-resolved order, so a restored queue lines up exactly as it
  /// did instead of being reshuffled on every launch.
  final List<Song> order;

  final int index;
  final Duration position;
  final bool shuffle;

  /// A `RepeatMode` name, kept as text so this model does not depend on the
  /// player controller.
  final String repeat;

  final String? label;

  Song? get current {
    final list = order.isEmpty ? queue : order;
    if (index < 0 || index >= list.length) return null;
    return list[index];
  }

  Map<String, dynamic> toJson() => {
    'queue': queue.map((s) => s.toJson()).toList(),
    'order': order.map((s) => s.toJson()).toList(),
    'index': index,
    'position': position.inMilliseconds,
    'shuffle': shuffle,
    'repeat': repeat,
    if (label != null) 'label': label,
  };

  static PlaybackState? fromJson(Map<String, dynamic> json) {
    final queue = _songs(json['queue']);
    if (queue.isEmpty) return null;
    return PlaybackState(
      queue: queue,
      order: _songs(json['order']),
      index: (json['index'] as num?)?.toInt() ?? 0,
      position: Duration(
        milliseconds: (json['position'] as num?)?.toInt() ?? 0,
      ),
      shuffle: json['shuffle'] as bool? ?? false,
      repeat: json['repeat'] as String? ?? 'off',
      label: json['label'] as String?,
    );
  }

  static List<Song> _songs(Object? raw) {
    if (raw is! List) return const <Song>[];
    return [
      for (final entry in raw)
        if (entry is Map) Song.fromJson(Map<String, dynamic>.from(entry)),
    ];
  }
}

/// Reads and writes [PlaybackState] to shared preferences.
class PlaybackMemory {
  PlaybackMemory({SharedPreferences? prefs}) : _prefs = prefs;

  final SharedPreferences? _prefs;

  static const _key = 'aria.playback';

  Future<PlaybackState?> load() async {
    try {
      final prefs = await _open();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return PlaybackState.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      // A row written by an older build is not worth failing a launch over.
      return null;
    }
  }

  Future<void> save(PlaybackState? state) async {
    try {
      final prefs = await _open();
      if (state == null) {
        await prefs.remove(_key);
        return;
      }
      await prefs.setString(_key, jsonEncode(state.toJson()));
    } catch (_) {
      // Losing the resume point is harmless, so it never surfaces.
    }
  }

  Future<SharedPreferences> _open() async =>
      _prefs ?? await SharedPreferences.getInstance();
}
