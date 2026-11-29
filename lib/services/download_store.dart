import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/song.dart';

/// Where a track stands in the offline cache.
enum DownloadStatus {
  /// Not downloaded and not scheduled.
  none,

  /// Waiting behind another track.
  queued,

  /// Bytes are being written right now.
  downloading,

  /// The whole file is on disk.
  done,

  /// The last attempt stopped early; [DownloadEntry.error] says why.
  failed,
}

/// One track's place in the offline cache.
class DownloadEntry {
  const DownloadEntry({
    required this.song,
    required this.status,
    this.received = 0,
    this.total = 0,
    this.at = 0,
    this.error,
  });

  final Song song;
  final DownloadStatus status;

  /// Bytes written so far — the file size once [status] is done.
  final int received;

  /// Expected bytes, or 0 while the length is still unknown.
  final int total;

  /// Milliseconds since the epoch when the download finished.
  final int at;

  final String? error;

  bool get isDone => status == DownloadStatus.done;
  bool get isBusy =>
      status == DownloadStatus.queued || status == DownloadStatus.downloading;

  /// 0..1, or null while the length is unknown.
  double? get progress {
    if (isDone) return 1;
    if (total <= 0) return null;
    return (received / total).clamp(0.0, 1.0);
  }

  DownloadEntry copyWith({
    DownloadStatus? status,
    int? received,
    int? total,
    int? at,
    String? error,
    bool clearError = false,
  }) => DownloadEntry(
    song: song,
    status: status ?? this.status,
    received: received ?? this.received,
    total: total ?? this.total,
    at: at ?? this.at,
    error: clearError ? null : (error ?? this.error),
  );
}

/// Remembers which tracks are available offline.
///
/// Only finished downloads are persisted: a queued or half-written file is
/// worthless after a relaunch, and resuming a partial stream is not worth the
/// bookkeeping when a whole track is a few megabytes. The file itself lives
/// next to the index, named after the video id.
class DownloadStore extends ChangeNotifier {
  DownloadStore({SharedPreferences? prefs, DateTime Function()? clock})
    : _prefs = prefs,
      _clock = clock ?? DateTime.now;

  static const _key = 'aria.downloads.v1';

  /// Written next to the files, but the extension only matters to the OS.
  static const fileExtension = 'm4a';

  final DateTime Function() _clock;
  SharedPreferences? _prefs;

  final _done = <String, DownloadEntry>{};

  /// Queued, downloading and failed entries. Never persisted.
  final _live = <String, DownloadEntry>{};

  bool _loaded = false;
  String _directory = '';
  Timer? _saveTimer;

  bool get isLoaded => _loaded;

  /// Absolute path of the folder the files are written to. Empty until
  /// [attachDirectory] is called by the manager.
  String get directory => _directory;

  int get count => _done.length;

  /// Everything the downloaded files take up.
  int get totalBytes =>
      _done.values.fold(0, (sum, entry) => sum + entry.received);

  /// Downloaded tracks, most recent first.
  List<DownloadEntry> get downloads {
    final entries = _done.values.toList();
    // Timestamps only resolve to the millisecond, so two tracks finishing back
    // to back fall back to the order they were added.
    final indexed = [for (var i = 0; i < entries.length; i++) (i, entries[i])];
    indexed.sort((a, b) {
      final byTime = b.$2.at.compareTo(a.$2.at);
      return byTime != 0 ? byTime : b.$1.compareTo(a.$1);
    });
    return [for (final pair in indexed) pair.$2];
  }

  /// Tracks queued or in flight, in the order they were asked for.
  List<DownloadEntry> get active =>
      _live.values.where((e) => e.isBusy).toList();

  bool get isBusy => _live.values.any((e) => e.isBusy);

  DownloadEntry? entryOf(String songId) => _done[songId] ?? _live[songId];

  DownloadStatus statusOf(String songId) =>
      entryOf(songId)?.status ?? DownloadStatus.none;

  bool isDownloaded(String songId) => _done.containsKey(songId);

  /// Where [song] is — or would be — written. Callers must confirm the file
  /// exists before handing the path to the player.
  String pathOf(String songId) {
    final safe = songId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return '$_directory${_directory.endsWith('/') ? '' : '/'}$safe.$fileExtension';
  }

  void attachDirectory(String path) {
    _directory = path;
  }

  // ---------------------------------------------------------------------------
  // State changes, driven by [DownloadManager]
  // ---------------------------------------------------------------------------

  void markQueued(Song song) {
    if (_done.containsKey(song.id)) return;
    _live[song.id] = DownloadEntry(song: song, status: DownloadStatus.queued);
    notifyListeners();
  }

  void markProgress(Song song, int received, int total) {
    final existing = _live[song.id];
    _live[song.id] =
        (existing ?? DownloadEntry(song: song, status: DownloadStatus.queued))
            .copyWith(
              status: DownloadStatus.downloading,
              received: received,
              total: total,
              clearError: true,
            );
    notifyListeners();
  }

  void markDone(Song song, int bytes) {
    final at = _clock().millisecondsSinceEpoch;
    _live.remove(song.id);
    _done[song.id] = DownloadEntry(
      song: song,
      status: DownloadStatus.done,
      received: bytes,
      total: bytes,
      at: at,
    );
    notifyListeners();
    _scheduleSave();
  }

  void markFailed(Song song, String error) {
    _live[song.id] = DownloadEntry(
      song: song,
      status: DownloadStatus.failed,
      error: error,
    );
    notifyListeners();
  }

  void markCancelled(Song song) {
    _live.remove(song.id);
    notifyListeners();
  }

  /// Drops a finished download. The file has to be deleted by the caller.
  void forget(Song song) {
    _live.remove(song.id);
    if (_done.remove(song.id) == null) {
      notifyListeners();
      return;
    }
    notifyListeners();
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
        debugPrint('Aria: could not read the download index: $e');
      }
    }
    _loaded = true;
    notifyListeners();
  }

  void _read(Map<String, dynamic> data) {
    _done.clear();
    final items = data['items'];
    if (items is! Map) return;
    items.forEach((key, value) {
      if (value is! Map) return;
      final map = Map<String, dynamic>.from(value);
      final songJson = map['song'];
      if (songJson is! Map) return;
      try {
        final song = Song.fromJson(Map<String, dynamic>.from(songJson));
        final bytes = (map['bytes'] as num?)?.toInt() ?? 0;
        _done['$key'] = DownloadEntry(
          song: song,
          status: DownloadStatus.done,
          received: bytes,
          total: bytes,
          at: (map['at'] as num?)?.toInt() ?? 0,
        );
      } catch (_) {
        // One unreadable row should not cost the whole index.
      }
    });
  }

  Map<String, dynamic> _snapshot() => {
    'items': {
      for (final entry in _done.entries)
        entry.key: {
          'song': entry.value.song.toJson(),
          'bytes': entry.value.received,
          'at': entry.value.at,
        },
    },
  };

  /// Downloads finish minutes apart, so a short debounce is enough to keep a
  /// batch from writing the index once per track.
  void _scheduleSave() {
    if (_saveTimer?.isActive ?? false) return;
    _saveTimer = Timer(const Duration(seconds: 2), _flush);
  }

  void _flush() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _prefs?.setString(_key, jsonEncode(_snapshot()));
  }

  @override
  void dispose() {
    _flush();
    super.dispose();
  }
}
