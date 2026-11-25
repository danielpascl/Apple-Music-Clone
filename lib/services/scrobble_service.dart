import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/scrobble_track.dart';
import '../models/song.dart';
import 'app_settings.dart';
import 'lastfm_scrobbler.dart';
import 'listen_stats.dart';
import 'listenbrainz_scrobbler.dart';
import 'scrobbler.dart';

/// Sends listens to every connected service.
///
/// The player is the only source of truth: a track is reported as "now playing"
/// when it starts and as a scrobble once [ListenStats] credits it, so the two
/// services always agree with the listening history the app already keeps.
///
/// A service that cannot be reached keeps its listen in a queue that survives a
/// relaunch. The queue is per service so that Last.fm having a bad day does not
/// cause ListenBrainz to receive the same listen twice.
class ScrobbleService extends ChangeNotifier {
  ScrobbleService({
    required AppSettings settings,
    required ListenStats stats,
    SharedPreferences? prefs,
    LastfmScrobbler? lastfm,
    Scrobbler? listenBrainz,
  }) : _settings = settings,
       _stats = stats,
       _prefs = prefs,
       _lastfm =
           lastfm ??
           LastfmScrobbler(
             apiKey: () => settings.lastfmApiKey,
             sharedSecret: () => settings.lastfmSecret,
             sessionKey: () => settings.lastfmSession,
           ),
       _listenBrainz =
           listenBrainz ??
           ListenBrainzScrobbler(token: () => settings.listenBrainzToken);

  static const _queueKey = 'aria.scrobble.v1';
  static const _maxPending = 200;
  static const _maxBatch = 50;

  final AppSettings _settings;
  final ListenStats _stats;
  SharedPreferences? _prefs;
  final Scrobbler _lastfm;
  final Scrobbler _listenBrainz;

  /// Exposed so Settings can drive the Last.fm authorisation dance, which the
  /// generic [Scrobbler] interface has no room for. Null when a test supplied
  /// a stand-in backend instead.
  LastfmScrobbler? get lastfm => _lastfm is LastfmScrobbler ? _lastfm : null;

  final _pending = <_PendingListen>[];
  Timer? _retry;
  int _attempt = 0;
  bool _flushing = false;
  bool _started = false;

  /// Last message from a service, shown in Settings so a silent token
  /// rejection is visible rather than guessed at.
  String? get status => _status;
  String? _status;

  /// Servers currently switched on and holding credentials.
  List<Scrobbler> get _active => [
    if (_settings.listenBrainzEnabled) _listenBrainz,
    if (_settings.lastfmEnabled) _lastfm,
  ];

  /// Number of listens still waiting to be delivered, for the Settings row.
  int get pendingCount => _pending.length;

  String? _startedSongId;
  DateTime? _startedAt;
  Song? _lastNowPlaying;
  DateTime? _lastNowPlayingAt;
  Listenable? _player;
  VoidCallback? _playerListener;

  /// Starts listening. Safe to call twice.
  Future<void> start(Listenable player, Song? Function() current) async {
    if (_started) return;
    _started = true;
    _prefs ??= await SharedPreferences.getInstance();
    _loadQueue();
    _stats.onCredit = _handleCredit;
    void listener() => _handleTrackChange(current());
    _player = player;
    _playerListener = listener;
    player.addListener(listener);
    _handleTrackChange(current());
    unawaited(flush());
  }

  @override
  void dispose() {
    if (_stats.onCredit == _handleCredit) _stats.onCredit = null;
    if (_player != null && _playerListener != null) {
      _player!.removeListener(_playerListener!);
    }
    _player = null;
    _playerListener = null;
    _retry?.cancel();
    _retry = null;
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Player events
  // ---------------------------------------------------------------------------

  void _handleTrackChange(Song? song) {
    if (song == null) {
      _startedSongId = null;
      return;
    }
    if (song.id == _startedSongId) return;
    _startedSongId = song.id;
    _startedAt = DateTime.now();
    if (!_settings.scrobbleNowPlaying) return;
    // A pause followed by a resume fires the same song again; one broadcast per
    // track is what the services expect.
    if (_lastNowPlaying?.id == song.id &&
        _lastNowPlayingAt != null &&
        DateTime.now().difference(_lastNowPlayingAt!) <
            const Duration(minutes: 5)) {
      return;
    }
    _lastNowPlaying = song;
    _lastNowPlayingAt = DateTime.now();
    final track = ScrobbleTrack.fromSong(song, playedAt: DateTime.now());
    if (track == null) return;
    for (final scrobbler in _active) {
      unawaited(
        scrobbler.nowPlaying(track).then((result) {
          if (result.outcome == ScrobbleOutcome.unauthorized) {
            _setStatus(result.message);
          }
        }),
      );
    }
  }

  void _handleCredit(Song song) {
    final started = _startedSongId == song.id ? _startedAt : null;
    final track = ScrobbleTrack.fromSong(
      song,
      playedAt: started ?? DateTime.now(),
    );
    if (track == null) return;
    for (final scrobbler in _active) {
      _enqueue(scrobbler, track);
    }
    if (_pending.isEmpty) return;
    unawaited(flush());
  }

  // ---------------------------------------------------------------------------
  // Delivery
  // ---------------------------------------------------------------------------

  /// Sends everything queued. Runs are serialised: a second call while one is
  /// in flight returns immediately, and the tail of the first run picks up any
  /// listen added meanwhile.
  Future<void> flush() async {
    if (_flushing) return;
    if (_active.isEmpty) return;
    _flushing = true;
    var retryNeeded = false;
    try {
      for (final scrobbler in _active) {
        final mine = _pending
            .where((p) => p.backend == scrobbler.name)
            .toList();
        if (mine.isEmpty) continue;
        final batch = mine.take(_maxBatch).toList();
        final result = await scrobbler.scrobble([
          for (final p in batch) p.track,
        ]);
        switch (result.outcome) {
          case ScrobbleOutcome.ok:
          case ScrobbleOutcome.ignored:
            _pending.removeWhere((p) => batch.contains(p));
          case ScrobbleOutcome.unauthorized:
            // The listen is not the problem, the credentials are; keeping it
            // would only grow the queue behind a dead token.
            _pending.removeWhere((p) => batch.contains(p));
            _setStatus(result.message);
          case ScrobbleOutcome.retry:
            retryNeeded = true;
            _setStatus(result.message);
        }
      }
    } finally {
      _flushing = false;
      _saveQueue();
    }
    if (retryNeeded) {
      _scheduleRetry();
    } else {
      _attempt = 0;
      _retry?.cancel();
      _retry = null;
      // More than one batch was queued; drain the rest right away.
      if (_pending.isNotEmpty) unawaited(flush());
    }
  }

  /// Retries with a growing gap so a service outage does not turn into a
  /// request every few seconds.
  void _scheduleRetry() {
    _retry?.cancel();
    const delays = [30, 120, 600, 1800];
    final seconds = delays[_attempt.clamp(0, delays.length - 1)];
    _attempt++;
    _retry = Timer(Duration(seconds: seconds), () => unawaited(flush()));
  }

  void _enqueue(Scrobbler scrobbler, ScrobbleTrack track) {
    final duplicate = _pending.any(
      (p) => p.backend == scrobbler.name && p.track.key == track.key,
    );
    if (duplicate) return;
    _pending.add(_PendingListen(backend: scrobbler.name, track: track));
    if (_pending.length > _maxPending) {
      // Drop the oldest: a listen from days ago is worth less than today's.
      _pending.removeRange(0, _pending.length - _maxPending);
    }
    _saveQueue();
  }

  void _setStatus(String? message) {
    if (message == null || message.isEmpty || message == _status) return;
    _status = message;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Persistence
  // ---------------------------------------------------------------------------

  void _loadQueue() {
    final raw = _prefs?.getString(_queueKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      for (final entry in decoded) {
        if (entry is! Map) continue;
        final backend = '${entry['b'] ?? ''}';
        final track = ScrobbleTrack.fromJson(entry['t']);
        if (backend.isEmpty || track == null) continue;
        _pending.add(_PendingListen(backend: backend, track: track));
      }
    } catch (_) {
      // A queue from an older build that no longer parses is simply dropped.
    }
  }

  void _saveQueue() {
    final prefs = _prefs;
    if (prefs == null) return;
    final encoded = jsonEncode([
      for (final p in _pending) {'b': p.backend, 't': p.track.toJson()},
    ]);
    unawaited(prefs.setString(_queueKey, encoded));
  }
}

class _PendingListen {
  const _PendingListen({required this.backend, required this.track});

  final String backend;
  final ScrobbleTrack track;
}
