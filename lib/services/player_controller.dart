import 'dart:async';
import 'dart:math';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../models/collection.dart';
import '../models/song.dart';
import 'playback_clock.dart';
import 'playback_memory.dart';
import 'yt_audio_source.dart';
import 'yt_music_api.dart';

enum RepeatMode { off, all, one }

/// Computes the playback order for a queue.
///
/// [anchor] — the song that must keep playing — is always preserved: when
/// [shuffle] is on it moves to the front and the rest are randomised, otherwise
/// the original queue order is kept and the anchor stays where it was.
///
/// This lives outside [PlayerController] so the ordering rules can be tested
/// without touching the native audio player.
List<Song> buildPlaybackOrder({
  required List<Song> queue,
  required bool shuffle,
  Song? anchor,
  Random? random,
}) {
  if (queue.isEmpty) return <Song>[];
  if (!shuffle) return List<Song>.from(queue);
  // A song that is not part of the queue cannot be preserved; fall back to the
  // head so the order still holds exactly the queued songs.
  final keep = anchor != null && queue.any((s) => s.id == anchor.id)
      ? anchor
      : queue.first;
  final rest = queue.where((s) => s.id != keep.id).toList()
    ..shuffle(random ?? Random());
  return <Song>[keep, ...rest];
}

/// True when both lists hold exactly the same songs in exactly the same order.
bool hasSameSongOrder(List<Song> a, List<Song> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].id != b[i].id) return false;
  }
  return true;
}

/// The opening run of a mix: the tapped song plus the [successors] tracks that
/// follow it in [source].
///
/// Nothing *before* the tapped row is included — the listener chose that row, so
/// the mix continues from there instead of rewinding to the top of the list.
List<Song> mixSeeds(Song song, List<Song> source, {int successors = 2}) {
  final at = source.indexWhere((s) => s.id == song.id);
  if (at < 0) return <Song>[song];
  final run = <Song>[source[at]];
  for (var i = at + 1; i < source.length && run.length <= successors; i++) {
    run.add(source[i]);
  }
  return run;
}

/// [seeds] followed by [fill], dropping repeats and stopping at [cap].
List<Song> mergeMix(List<Song> seeds, List<Song> fill, {int cap = 50}) {
  final out = <Song>[...seeds];
  final seen = seeds.map((s) => s.id).toSet();
  for (final song in fill) {
    if (out.length >= cap) break;
    if (!seen.add(song.id)) continue;
    out.add(song);
  }
  return out;
}

/// The part of [AudioPlayer] used to start playback.
///
/// Kept separate so tests can model the real contract — `play()` completes only
/// when playback stops — without blocking the native fake platform itself.
abstract class PlaybackStarter {
  Future<void> play();
}

/// Asks the platform for the audio focus back after an interruption.
///
/// Completes true when the focus was granted. Android never reports the end of
/// a permanent loss — a call, a video in another app — because `audio_session`
/// abandons the focus request while the other app holds it, so the only way to
/// learn that the interruption is over is to ask again.
typedef AudioSessionActivator = Future<bool> Function();

/// Re-requests the audio focus from the real platform.
Future<bool> _requestAudioFocus() async {
  try {
    final session = await AudioSession.instance;
    return await session.setActive(true);
  } catch (error) {
    debugPrint('Aria: could not reactivate the audio session: $error');
    return false;
  }
}

/// Owns the single [AudioPlayer] and every queue / transport operation.
///
/// The queue is published to the player as one [ConcatenatingAudioSource] of
/// lazily-resolved [YtAudioSource]s, so skipping never re-resolves the whole
/// list and each stream URL is only fetched when its bytes are needed.
///
/// [localPath] lets the player prefer a downloaded file over the stream. It is
/// asked per track, so a download that finishes mid-queue is picked up the next
/// time that track is loaded without rebuilding the queue.
///
/// Position updates are throttled before notifying listeners — the raw
/// `positionStream` ticks many times a second during playback, which would
/// otherwise rebuild the widget tree on every tick.
class PlayerController extends ChangeNotifier {
  PlayerController({
    required YtMusicApi api,
    AudioPlayer? player,
    double speed = 1,
    Duration crossfade = Duration.zero,
    Duration loadTimeout = const Duration(seconds: 15),
    PlaybackStarter? playbackStarter,
    AudioSessionActivator? activator,
    String? Function(Song song)? localPath,
    this.onLoadError,
  }) : _loadTimeout = loadTimeout,
       _api = api,
       _player = player ?? AudioPlayer(),
       _playbackStarter = playbackStarter,
       _activateSession = activator ?? _requestAudioFocus,
       _localPath = localPath,
       _speed = speed.clamp(0.5, 2.0),
       _crossfade = crossfade < Duration.zero ? Duration.zero : crossfade;

  /// Reports a failed load to this callback. Used to mark a rejected Android
  /// audio effect as unavailable.
  final void Function(Object error)? onLoadError;

  /// Called when the current track changes, so the caller can remember the
  /// session for the next launch. Position updates never fire it.
  void Function()? onTrackChanged;
  String? _announcedSongId;

  /// Bounds a platform load that neither completes nor errors. Some devices
  /// leave the player at 0:00 forever when an audio effect fails during
  /// activation, before `just_audio` gets to load the audio source.
  final Duration _loadTimeout;

  final YtMusicApi _api;
  AudioPlayer _player;
  final PlaybackStarter? _playbackStarter;
  final AudioSessionActivator _activateSession;
  final String? Function(Song song)? _localPath;
  final _random = Random();

  final _queue = <Song>[];
  List<Song> _order = <Song>[];
  ConcatenatingAudioSource? _concat;

  int _index = -1;
  bool _loading = false;
  bool _reordering = false;
  bool _disposed = false;
  int _loadToken = 0;
  int _mixToken = 0;
  final _mixPending = <String>{};
  bool _tailFilling = false;
  String? _mixSeedId;
  bool _completed = false;
  bool _lastAutoPlay = true;

  /// True when the app should keep playing once the interruption that paused it
  /// is over. Cleared by any pause the user (or the app) asked for.
  bool _resumeAfterInterruption = false;

  /// Invalidates an in-flight [_resumeFromInterruption] when the intent goes
  /// away while the focus request is still pending.
  int _resumeEpoch = 0;

  /// Guards against overlapping focus requests.
  bool _resuming = false;

  /// Ticks while a permanent focus loss is still in effect.
  Timer? _resumeRetry;
  int _resumeAttempts = 0;

  String? _error;
  bool _shuffle = false;
  RepeatMode _repeat = RepeatMode.off;
  double _volume = 1;
  String? _sourceLabel;

  Duration _crossfade = Duration.zero;
  double _speed = 1;
  double _crossfadeFactor = 1;
  double _sleepFactor = 1;
  double _appliedVolume = 1;

  /// When the sleep timer fires. Null when it is not running.
  DateTime? _sleepUntil;
  bool _sleepAtTrackEnd = false;
  bool _sleepFiring = false;
  Duration? _sleepRemaining;
  Timer? _sleepTick;
  Timer? _sleepFade;

  Timer? _tickThrottle;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<int?>? _indexSub;

  /// Raw (unshuffled) queue.
  List<Song> get queue => List.unmodifiable(_queue);

  /// Playback order — equals [queue] unless shuffle is on.
  List<Song> get order => List.unmodifiable(_order);

  Song? get current {
    final list = _order.isEmpty ? _queue : _order;
    if (_index < 0 || _index >= list.length) return null;
    return list[_index];
  }

  int get currentIndex => _index;
  bool get isLoading => _loading;
  String? get error => _error;
  bool get isPlaying => _player.playing;
  bool get hasQueue => _queue.isNotEmpty;
  bool get shuffleEnabled => _shuffle;
  RepeatMode get repeatMode => _repeat;
  double get volume => _volume;
  String? get sourceLabel => _sourceLabel;

  /// How much of the track's tail and the next track's head the fade covers.
  Duration get crossfade => _crossfade;

  double get playbackSpeed => _speed;

  /// Combines the crossfade ramp and the sleep-timer fade into the multiplier
  /// applied on top of [volume].
  ///
  /// Kept apart from [volume] because the listener's own setting must not be
  /// rewritten by an animation: the slider stays where they left it while the
  /// output level moves.
  double get gain => _crossfadeFactor * _sleepFactor;

  /// Effective output level, which is what the fades actually apply.
  double get effectiveVolume => (_volume * gain).clamp(0.0, 1.0);

  /// Time left on the sleep timer, or null when it is not armed.
  Duration? get sleepRemaining => _sleepRemaining;

  /// Wall-clock instant the timer fires, or null when it is not armed.
  DateTime? get sleepEndsAt => _sleepUntil;

  /// True when the timer is set to stop at the end of the current track rather
  /// than at a wall-clock time.
  bool get sleepAtTrackEnd => _sleepAtTrackEnd;

  bool get sleepArmed => _sleepTick != null || _sleepAtTrackEnd || _sleepFiring;

  Duration get position => _player.position;
  Duration? get duration => _player.duration ?? current?.duration;

  double get progress {
    final total = duration?.inMilliseconds ?? 0;
    if (total <= 0) return 0;
    return (position.inMilliseconds / total).clamp(0.0, 1.0);
  }

  bool isCurrent(Song song) => current?.id == song.id;

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  void bind() {
    _stateSub ??= _player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        // `completed` keeps firing while the player sits at the end of the
        // source, so only react to the transition into it.
        if (!_completed) {
          _completed = true;
          _handleCompletion();
        }
      } else {
        _completed = false;
      }
      _notifyThrottled(immediate: true);
    });

    _positionSub ??= _player.positionStream.listen((_) {
      _updateCrossfade();
      _applyGain();
      _notifyThrottled();
    });

    _indexSub ??= _player.currentIndexStream.listen((index) {
      // While a load or a live reorder is in flight the platform reports the
      // indices of a half-built list; ignore those so [_index] cannot drift
      // away from [_order].
      if (_loading || _reordering) return;
      if (index != null && index >= 0 && index < _order.length) {
        _index = index;
        _notifyThrottled(immediate: true);
      }
    });

    _player.setVolume(_volume);
    _player.setSpeed(_speed);
  }

  /// Starts playback without waiting for it to end.
  ///
  /// `AudioPlayer.play()` only completes when playback stops, pauses or runs
  /// out, so awaiting it stalls every caller behind it until the track is
  /// over. That silently broke the mix: `_load` awaited `play()`, so
  /// `playSong` never returned, so `playMix` never reached the radio fill and
  /// the queue stayed on its three seeds. It also held back `_prefetchNext`
  /// and the notify that follows it.
  void _startPlayback() {
    final starter = _playbackStarter;
    final play = starter == null ? _player.play() : starter.play();
    unawaited(
      play.catchError((Object error, StackTrace stack) {
        debugPrint('Aria: could not start playback: $error\n$stack');
      }),
    );
  }

  /// Reacts to a platform audio interruption — a call, a video in another app.
  ///
  /// `just_audio`'s own handler is deliberately disabled for this player
  /// (`handleInterruptions: false`): it throws the resume intent away the
  /// moment anything pauses the player, and it never resumes after a permanent
  /// loss — which is exactly the WhatsApp-call case. The intent lives in
  /// [_resumeAfterInterruption], and only a pause someone asked for clears it.
  void handleInterruption(AudioInterruptionEvent event) {
    if (_disposed) return;
    // A duck only lowers the volume, so there is nothing to undo later.
    if (event.type == AudioInterruptionType.duck) return;

    if (event.begin) {
      _resumeAfterInterruption = _player.playing;
      if (_player.playing) unawaited(_pauseForInterruption());
      return;
    }

    // `unknown` covers both a permanent loss and the end of an iOS
    // interruption without `shouldResume`, so both have to resume as well.
    if (_resumeAfterInterruption) unawaited(_resumeFromInterruption());
  }

  /// Retries a resume that the platform never announced.
  ///
  /// A permanent focus loss — another app playing music, a video — is never
  /// followed by an "interruption ended" callback: `audio_session` drops the
  /// focus request while the other app holds it, so the only moment Aria can
  /// learn that the interruption is over is when it comes back to the
  /// foreground. Safe to call at any time; it does nothing without an intent.
  void resumeAfterInterruption() {
    if (_disposed || !_resumeAfterInterruption) return;
    _resumeAttempts = 0;
    unawaited(_resumeFromInterruption());
  }

  /// Pauses without discarding the resume intent recorded by [handleInterruption].
  Future<void> _pauseForInterruption() async {
    try {
      await _player.pause();
    } catch (error) {
      debugPrint('Aria: could not pause for an interruption: $error');
    }
    _notifyThrottled(immediate: true);
  }

  /// Forgets a pending resume because someone asked for the pause.
  ///
  /// Every app-initiated pause goes through here: a user tapping pause while a
  /// call is in progress must not have the track come back on its own.
  void _cancelResume() {
    if (!_resumeAfterInterruption) return;
    _resumeAfterInterruption = false;
    _resumeEpoch++;
    _resumeRetry?.cancel();
    _resumeRetry = null;
    _resumeAttempts = 0;
  }

  /// Re-requests the audio focus, then continues where the interruption left off.
  ///
  /// On a permanent loss the focus request is refused for as long as the other
  /// app keeps it — a call does not announce its end — so a refused request is
  /// retried a few times before the intent is dropped.
  Future<void> _resumeFromInterruption() async {
    if (_resuming || _disposed) return;
    _resuming = true;
    final epoch = ++_resumeEpoch;
    try {
      final granted = await _activateSession();
      if (_disposed || epoch != _resumeEpoch) return;
      if (!granted) {
        _scheduleResumeRetry();
        return;
      }
      _resumeRetry?.cancel();
      _resumeRetry = null;
      _resumeAttempts = 0;
      if (_player.playing || _completed || current == null) {
        _resumeAfterInterruption = false;
        return;
      }
      _resumeAfterInterruption = false;
      _startPlayback();
      _notifyThrottled(immediate: true);
    } finally {
      _resuming = false;
    }
  }

  /// Keeps asking for the focus back while the interrupting app holds it.
  ///
  /// Deliberately short: the reliable signal that a permanent loss is over is
  /// the app coming back to the foreground ([resumeAfterInterruption]), and a
  /// long poll would keep stealing focus back from the app the listener is
  /// actually using.
  void _scheduleResumeRetry() {
    if (_disposed || !_resumeAfterInterruption) return;
    if (_resumeAttempts >= 3) {
      _resumeAttempts = 0;
      return;
    }
    _resumeRetry?.cancel();
    _resumeAttempts++;
    _resumeRetry = Timer(const Duration(seconds: 2), () {
      if (_disposed || !_resumeAfterInterruption) return;
      unawaited(_resumeFromInterruption());
    });
  }

  /// Pushes [effectiveVolume] to the platform, skipping redundant calls.
  ///
  /// Called on every position tick, so the guard against a no-op write matters:
  /// each `setVolume` is a platform round-trip.
  void _applyGain() {
    final next = effectiveVolume;
    if ((next - _appliedVolume).abs() < 0.004) return;
    _appliedVolume = next;
    _player.setVolume(next);
  }

  /// Recomputes the crossfade ramp for the current playback position.
  void _updateCrossfade() {
    if (_crossfade <= Duration.zero) {
      _crossfadeFactor = 1;
      return;
    }
    _crossfadeFactor = crossfadeGain(
      position: _player.position,
      duration: _player.duration,
      crossfade: _crossfade,
    );
  }

  void _notifyThrottled({bool immediate = false}) {
    _announceTrack();
    if (immediate) {
      _tickThrottle?.cancel();
      _tickThrottle = null;
      notifyListeners();
      return;
    }
    if (_tickThrottle?.isActive ?? false) return;
    _tickThrottle = Timer(const Duration(milliseconds: 240), notifyListeners);
  }

  /// Reports a track change to [onTrackChanged] once per song.
  ///
  /// Notifications fire on every tick, so the id is compared first: a seek or a
  /// volume change must not rewrite the saved session.
  void _announceTrack() {
    final id = current?.id;
    if (id == _announcedSongId) return;
    _announcedSongId = id;
    if (id != null) onTrackChanged?.call();
  }

  void _handleCompletion() {
    if (_order.isEmpty) return;

    // A sleep timer that was asked to stop at the end of the track wins over
    // repeat: the listener wants silence next, not another round.
    if (_sleepAtTrackEnd) {
      _sleepAtTrackEnd = false;
      _cancelResume();
      _player.pause();
      _player.seek(
        Duration.zero,
        index: max(0, min(_index, _order.length - 1)),
      );
      _notifyThrottled(immediate: true);
      return;
    }

    if (_repeat == RepeatMode.one) {
      _player.seek(Duration.zero);
      _startPlayback();
      return;
    }

    // just_audio advances to the next child itself with repeat off, and emits
    // `completed` only once the whole concatenation is finished. Seeking back
    // here used to pin the player to the same index (or to the three mix
    // seeds), which is what the listener saw as a loop. Only restart when the
    // platform really ran out of queue.
    if (_player.hasNext) {
      unawaited(_player.seekToNext());
      return;
    }

    // A mix can still be waiting on its radio when the last seed ends, and a
    // failed radio leaves a three-song queue. Refilling before wrapping is what
    // stops the mix from restarting itself, which the listener heard as the
    // same three tracks on repeat.
    if (_mixSeedId != null) {
      unawaited(_finishMixTail());
      return;
    }

    if (_repeat == RepeatMode.all) {
      _player.seek(Duration.zero, index: 0);
      _startPlayback();
      return;
    }
    _cancelResume();
    _player.pause();
    _player.seek(Duration.zero, index: 0);
    _notifyThrottled(immediate: true);
  }

  /// Refills the mix, or applies the normal end-of-queue behaviour when
  /// nothing could be added.
  Future<void> _finishMixTail() async {
    if (await _refillMixTail()) return;
    if (_disposed || _order.isEmpty) return;
    if (_repeat == RepeatMode.all) {
      _player.seek(Duration.zero, index: 0);
      _startPlayback();
      return;
    }
    _cancelResume();
    _player.pause();
    _player.seek(Duration.zero, index: 0);
    _notifyThrottled(immediate: true);
  }

  /// Appends the seed's radio to a mix that ran out, and continues playing.
  ///
  /// Returns true when the queue grew, so the caller knows not to wrap.
  Future<bool> _refillMixTail() async {
    final seed = _mixSeedId;
    if (seed == null || _tailFilling) return false;
    _tailFilling = true;
    try {
      final fill = await _api.songRadio(seed, limit: 40);
      if (_disposed) return false;
      final merged = mergeMix(_order, fill);
      if (merged.length <= _order.length) return false;
      await _appendMix(merged.sublist(_order.length));
      if (_disposed) return false;
      if (_player.hasNext) unawaited(_player.seekToNext());
      return true;
    } catch (e) {
      debugPrint('Aria: could not refill the mix tail: $e');
      return false;
    } finally {
      _tailFilling = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Queue
  // ---------------------------------------------------------------------------

  /// Rebinds the transport streams and settings to a replacement player.
  ///
  /// Used when an Android audio effect cannot be initialised: `just_audio`
  /// attaches effects from the player's constructor, so the only way to drop a
  /// broken effect is to build a fresh player without its pipeline.
  Future<void> replacePlayer(AudioPlayer next) async {
    if (next == _player) return;
    final wasPlaying = _lastAutoPlay;
    final where = _player.position;
    _stateSub?.cancel();
    _positionSub?.cancel();
    _indexSub?.cancel();
    _stateSub = null;
    _positionSub = null;
    _indexSub = null;
    await _player.dispose();
    _player = next;
    bind();
    await _player.setLoopMode(switch (_repeat) {
      RepeatMode.off => LoopMode.off,
      RepeatMode.all => LoopMode.all,
      RepeatMode.one => LoopMode.one,
    });
    await _player.setShuffleModeEnabled(_shuffle);
    final song = current;
    if (song != null) {
      await _load(song, position: where, autoPlay: wasPlaying);
    }
  }

  /// Retries the current track without replacing the queue.
  ///
  /// The error banner can appear after a native `setAudioSource` failure. In
  /// that case the Dart queue and `ConcatenatingAudioSource` still exist, so
  /// `playSong` would take its same-order fast path and never reload the source.
  Future<void> retry() async {
    final song = current;
    if (song == null) {
      clearError();
      return;
    }
    _error = null;
    await _load(song);
  }

  Future<void> playSong(
    Song song, {
    List<Song>? queue,
    String? label,
    bool? shuffle,
  }) async {
    final list = (queue == null || queue.isEmpty)
        ? <Song>[song]
        : List<Song>.from(queue);
    if (!list.any((s) => s.id == song.id)) list.insert(0, song);

    // Tapping a row while its list is already the live queue (the Queue view,
    // or the same track list playing now) should just jump to that row.
    // Rebuilding would reshuffle the order and re-resolve the stream, which is
    // what made playback appear to change tracks on its own.
    final sameOrder =
        !_loading &&
        _concat != null &&
        (shuffle == null || shuffle == _shuffle) &&
        hasSameSongOrder(list, _order);
    if (sameOrder) {
      final at = list.indexWhere((s) => s.id == song.id);
      _sourceLabel = label ?? _sourceLabel;
      // A notification replay, a queue-row tap or a swipe-dismiss resume can
      // re-invoke playSong for the track that is already current. Seeking to
      // zero made it look like the song changed (or restarted from the top).
      final alreadyCurrent = at == _index;
      _mixSeedId = null;
      _index = at;
      if (!alreadyCurrent) {
        await _player.seek(Duration.zero, index: at);
      }
      if (!_player.playing) _startPlayback();
      _prefetchNext();
      _notifyThrottled(immediate: true);
      return;
    }

    if (shuffle != null) _shuffle = shuffle;
    _queue
      ..clear()
      ..addAll(list);
    _sourceLabel = label;
    _mixSeedId = null;
    _rebuildOrder(anchor: song);
    await _load(current ?? song);
  }

  /// Starts a mix from [song] instead of replaying [source] in file order.
  ///
  /// Playing a track out of a list used to queue the whole list verbatim, so
  /// tapping the 20th row of a search result marched through rows 21, 22, 23…
  /// Here the tapped song is followed by the two tracks below it in the list
  /// (the ones the listener was visibly about to get), and the rest of the
  /// queue is filled from the song's own radio — same genre, comparable
  /// popularity — so the queue keeps going instead of dead-ending.
  ///
  /// Falls back to [source] when the radio comes back empty, which keeps the
  /// tap working offline.
  Future<void> playMix(
    Song song, {
    required List<Song> source,
    String? label,
    bool shuffle = false,
  }) async {
    final seeds = mixSeeds(song, source);

    // Start the tapped song first. The radio used to be awaited here, which
    // held the tap hostage for up to the 20 s request timeout: no spinner, no
    // error, and a player showing a track that never began. The queue is
    // extended afterwards instead, so a slow or unreachable radio can delay
    // the tail of the mix but never the first note.
    await playSong(song, queue: seeds, label: label, shuffle: shuffle);
    _mixSeedId = song.id;

    // A re-tap can hit playSong's "already the live queue" shortcut, which
    // deliberately leaves _mixToken alone. That used to skip the extension and
    // strand the listener on the three seeds. Fetch the radio once per live
    // mix instead: a mix token marks an in-flight fill, so a second tap while
    // one is running does not start a duplicate request.
    if (_disposed || shuffle || !_mixPending.add(song.id)) return;

    final token = _mixToken;
    try {
      await _extendMix(song: song, seeds: seeds, source: source, token: token);
    } finally {
      _mixPending.remove(song.id);
    }
  }

  /// Fills the queue behind [seeds] with [song]'s radio, or with the rest of
  /// [source] when the radio comes back empty.
  ///
  /// [token] pins this fill to the load that started it: tapping another track
  /// bumps [_mixToken], so a slow response cannot append stale neighbours to a
  /// queue the listener has already moved on from.
  Future<void> _extendMix({
    required Song song,
    required List<Song> seeds,
    required List<Song> source,
    required int token,
  }) async {
    var fill = const <Song>[];
    try {
      fill = await _api.songRadio(song.id, limit: 40);
    } catch (e) {
      debugPrint('Aria: radio failed for ${song.id}: $e');
    }
    if (_disposed || token != _mixToken) return;

    if (fill.isEmpty) {
      // No radio (offline, or the track has none), so keep walking down the
      // list the listener was looking at instead of dead-ending after the
      // seeds.
      final at = source.indexWhere((s) => s.id == song.id);
      if (at < 0) return;
      fill = source.sublist(min(at + seeds.length, source.length));
    }

    var extra = mergeMix(seeds, fill).sublist(seeds.length);
    if (extra.isEmpty) {
      // Some tracks return a "radio" made entirely of the seed songs. That
      // still leaves a three-song loop, so fall back to the rest of the list
      // the listener was looking at.
      final at = source.indexWhere((s) => s.id == song.id);
      if (at >= 0) {
        extra = mergeMix(
          seeds,
          source.sublist(min(at + seeds.length, source.length)),
        ).sublist(seeds.length);
      }
    }
    await _appendMix(extra);
  }

  /// Appends [extra] to the live queue without disturbing what is playing.
  Future<void> _appendMix(List<Song> extra) async {
    if (_order.isEmpty || extra.isEmpty) return;

    final seen = {for (final s in _queue) s.id};
    final fresh = <Song>[
      for (final s in extra)
        if (seen.add(s.id)) s,
    ];
    if (fresh.isEmpty) return;

    _queue.addAll(fresh);
    _order.addAll(fresh);

    // The queue is the source of truth here, not the player: a mix must still
    // fill in when the load that preceded it failed (offline, unavailable
    // track), otherwise the tail of the mix is lost for good.
    final concat = _concat;
    if (concat != null) {
      try {
        await concat.addAll([for (final s in fresh) _sourceFor(s)]);
      } catch (e, st) {
        debugPrint('Aria: could not extend mix: $e\n$st');
        // A native insert failure leaves the platform with the old, shorter
        // child list while Dart already grew [_order]. Skipping then dies on
        // the last child the platform knows, which the listener hears as a
        // three-song loop. Rebuild the concatenation so both sides agree.
        await _resyncSource();
        return;
      }
    }
    if (_disposed) return;
    _notifyThrottled(immediate: true);
  }

  Future<void> playCollection(Collection collection) async {
    _mixToken++;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final resolved = await _api.getCollection(collection);
      final songs = resolved?.songs ?? const <Song>[];
      if (songs.isEmpty) {
        _error = 'Nothing to play in ${collection.title}';
        _loading = false;
        notifyListeners();
        return;
      }
      _loading = false;
      await playSong(songs.first, queue: songs, label: collection.title);
    } catch (e) {
      _loading = false;
      _error = 'Could not load ${collection.title}';
      notifyListeners();
    }
  }

  /// A downloaded file wins over the stream, so playback survives a lost
  /// connection. The queue source list is built once, so this decision is made
  /// per track at build time and again on every [enqueue].
  AudioSource _sourceFor(Song song) {
    final path = _localPath?.call(song);
    if (path != null) {
      return AudioSource.file(path, tag: mediaItemFor(song));
    }
    return YtAudioSource(song: song, api: _api);
  }

  /// Rebuilds the native concatenation from [_order] after a failed insert or
  /// remove, keeping the current track and position. Without this the platform
  /// keeps a shorter child list than Dart's order and skipping silently dies.
  Future<void> _resyncSource() async {
    if (_disposed || _order.isEmpty) return;
    final token = ++_loadToken;
    final keep = (_index >= 0 && _index < _order.length) ? _index : 0;
    final position = _player.position;
    final wasPlaying = _player.playing;

    final sources = <AudioSource>[for (final s in _order) _sourceFor(s)];
    final concat = ConcatenatingAudioSource(children: sources);
    _concat = concat;
    _index = keep;
    try {
      await _player.setAudioSource(
        concat,
        initialIndex: keep,
        initialPosition: position,
      );
      if (token != _loadToken || _disposed) return;
      _crossfadeFactor = 1;
      _appliedVolume = -1;
      await _player.setSpeed(_speed);
      _applyGain();
      if (wasPlaying) _startPlayback();
      _prefetchNext();
    } catch (e, st) {
      debugPrint('Aria: could not rebuild the queue: $e\n$st');
    }
    _notifyThrottled(immediate: true);
  }

  Future<void> enqueue(Song song, {bool nextUp = false}) async {
    if (_queue.any((s) => s.id == song.id)) return;
    _queue.add(song);

    final concat = _concat;
    if (concat == null || _order.isEmpty) {
      _notifyThrottled(immediate: true);
      return;
    }

    final at = nextUp ? min(_index + 1, _order.length) : _order.length;
    _order.insert(at, song);
    try {
      await concat.insert(at, _sourceFor(song));
    } catch (e, st) {
      debugPrint('Aria: could not enqueue ${song.id}: $e\n$st');
    }
    _notifyThrottled(immediate: true);
  }

  Future<void> removeAt(int index) async {
    if (index < 0 || index >= _order.length) return;
    final wasPlaying = _player.playing;
    final song = _order[index];
    final removingCurrent = index == _index;

    _order.removeAt(index);
    _queue.removeWhere((s) => s.id == song.id);

    if (_order.isEmpty) {
      _cancelResume();
      await _player.stop();
      _concat = null;
      _index = -1;
      _notifyThrottled(immediate: true);
      return;
    }

    if (removingCurrent) {
      _index = min(index, _order.length - 1);
      await _load(_order[_index], autoPlay: wasPlaying);
      return;
    }

    if (index < _index) _index--;
    try {
      await _concat?.removeAt(index);
    } catch (e, st) {
      debugPrint('Aria: could not remove queue item: $e\n$st');
    }
    _notifyThrottled(immediate: true);
  }

  /// Builds [_order] from [_queue] and keeps [_index] on [anchor].
  void _rebuildOrder({Song? anchor}) {
    if (_queue.isEmpty) {
      _order = <Song>[];
      _index = -1;
      return;
    }
    final keep =
        anchor ??
        (_index >= 0 && _index < _order.length ? _order[_index] : null) ??
        (_index >= 0 && _index < _queue.length ? _queue[_index] : null);
    _order = buildPlaybackOrder(
      queue: _queue,
      shuffle: _shuffle,
      anchor: keep,
      random: _random,
    );
    final at = keep == null ? -1 : _order.indexWhere((s) => s.id == keep.id);
    _index = at >= 0 ? at : 0;
  }

  // ---------------------------------------------------------------------------
  // Session snapshot
  // ---------------------------------------------------------------------------

  /// The queue, position and modes of the current session, or null when
  /// nothing has been played yet.
  PlaybackState? snapshot() {
    final song = current;
    if (song == null) return null;
    return PlaybackState(
      queue: List<Song>.from(_queue),
      order: List<Song>.from(_order),
      index: _index,
      position: _player.position,
      shuffle: _shuffle,
      repeat: _repeat.name,
      label: _sourceLabel,
    );
  }

  /// Puts a saved session back into the player without starting playback.
  ///
  /// The bar reappears paused at the last track, which is what makes the app
  /// feel like it never stopped. Only the queue, modes and the stream of the
  /// current track are rebuilt; playing is left to the listener.
  Future<void> restore(PlaybackState state) async {
    final song = state.current;
    if (song == null) return;

    _mixToken++;
    _shuffle = state.shuffle;
    _repeat = RepeatMode.values.firstWhere(
      (mode) => mode.name == state.repeat,
      orElse: () => RepeatMode.off,
    );
    _queue
      ..clear()
      ..addAll(state.queue);
    _order = List<Song>.from(state.order);
    if (_order.isEmpty) _order = List<Song>.from(state.queue);
    final at = _order.indexWhere((s) => s.id == song.id);
    _index = at >= 0 ? at : 0;
    _sourceLabel = state.label;
    // Marked as already announced so replaying the snapshot does not
    // immediately write it back.
    _announcedSongId = song.id;

    await _player.setLoopMode(switch (_repeat) {
      RepeatMode.off => LoopMode.off,
      RepeatMode.all => LoopMode.all,
      RepeatMode.one => LoopMode.one,
    });
    await _player.setShuffleModeEnabled(_shuffle);

    await _load(song, position: state.position, autoPlay: false);
  }

  // ---------------------------------------------------------------------------
  // Transport
  // ---------------------------------------------------------------------------

  Future<void> _load(
    Song song, {
    Duration? position,
    bool autoPlay = true,
  }) async {
    final token = ++_loadToken;
    _mixToken++;
    _loading = true;
    _error = null;
    notifyListeners();

    try {
      final local = _localPath?.call(song);

      // Resolve the first URL up front so an unavailable track surfaces as a
      // readable error instead of a silent failure inside the byte proxy. A
      // cached copy needs no URL at all.
      if (local == null) {
        final url = await _api.streamUrl(song);
        if (token != _loadToken) return;
        if (url == null || url.isEmpty) {
          _error = 'This track is unavailable';
          _loading = false;
          notifyListeners();
          return;
        }
      }

      final songs = _order.isEmpty ? <Song>[song] : _order;
      final sources = <AudioSource>[for (final s in songs) _sourceFor(s)];
      final concat = ConcatenatingAudioSource(children: sources);
      _concat = concat;

      final index = (_index < 0 || _index >= sources.length) ? 0 : _index;
      _index = index;

      await _player
          .setAudioSource(
            concat,
            initialIndex: index,
            initialPosition: position ?? Duration.zero,
          )
          .timeout(_loadTimeout);
      // A newer load superseded this one while the platform was loading.
      if (token != _loadToken) return;

      _loading = false;
      // A fresh source resets the platform's rate, so re-apply it here rather
      // than relying on the previous track's setting carrying over.
      _crossfadeFactor = 1;
      _appliedVolume = -1;
      await _player.setSpeed(_speed);
      _applyGain();
      _announceTrack();
      notifyListeners();

      _lastAutoPlay = autoPlay;
      if (autoPlay) _startPlayback();
      _prefetchNext();
    } catch (e, st) {
      debugPrint('Aria: playback failed for ${song.id}: $e\n$st');
      if (token != _loadToken) return;
      onLoadError?.call(e);
      _loading = false;
      _error = 'Playback failed';
      notifyListeners();
    }
  }

  /// Resolves the URLs of the next few tracks in the background so the gap
  /// between tracks stays short. Tracks with a local copy need no URL.
  void _prefetchNext() {
    if (_order.isEmpty) return;
    final upcoming = <Song>[];
    for (var step = 1; step <= 3; step++) {
      final i = _index + step;
      if (i >= _order.length) break;
      final song = _order[i];
      if (_localPath?.call(song) != null) continue;
      upcoming.add(song);
    }
    if (upcoming.isNotEmpty) _api.prefetch(upcoming);
  }

  Future<void> toggle() async {
    if (current == null) return;
    if (_player.playing) {
      _cancelResume();
      await _player.pause();
    } else {
      if (_player.processingState == ProcessingState.completed) {
        await _player.seek(Duration.zero);
      }
      _startPlayback();
    }
    _notifyThrottled(immediate: true);
  }

  Future<void> next({bool auto = false}) async {
    if (_order.length < 2) {
      if (auto) {
        _cancelResume();
        await _player.pause();
      }
      await _player.seek(Duration.zero);
      return;
    }
    if (_player.hasNext) {
      await _player.seekToNext();
    } else if (_concat != null && _concat!.children.length < _order.length) {
      // The platform lost children (failed insert) while Dart's order grew.
      await _resyncSource();
      return;
    } else {
      await _player.seek(Duration.zero, index: 0);
    }
    _notifyThrottled(immediate: true);
  }

  Future<void> previous() async {
    if (_order.length < 2) {
      await _player.seek(Duration.zero);
      return;
    }
    if (_player.position.inSeconds > 4) {
      await _player.seek(Duration.zero);
      return;
    }
    if (_player.hasPrevious) {
      await _player.seekToPrevious();
    } else {
      await _player.seek(Duration.zero, index: _order.length - 1);
    }
    _notifyThrottled(immediate: true);
  }

  Future<void> seek(Duration target) async {
    final total = duration;
    final clamped = target < Duration.zero
        ? Duration.zero
        : (total != null && target > total ? total : target);
    await _player.seek(clamped);
    _notifyThrottled(immediate: true);
  }

  Future<void> seekToFraction(double fraction) async {
    final total = duration;
    if (total == null || total.inMilliseconds <= 0) return;
    final ms = (total.inMilliseconds * fraction.clamp(0.0, 1.0)).round();
    await seek(Duration(milliseconds: ms));
  }

  Future<void> setVolume(double value) async {
    _volume = value.clamp(0.0, 1.0);
    _appliedVolume = -1;
    _applyGain();
    notifyListeners();
  }

  /// Changes the playback rate. Clamped so a bad value cannot stall the player.
  Future<void> setSpeed(double value) async {
    final next = value.clamp(0.5, 2.0);
    if (_speed == next) return;
    _speed = next;
    await _player.setSpeed(next);
    notifyListeners();
  }

  /// Sets how long the fade at each end of a track lasts.
  Future<void> setCrossfade(Duration value) async {
    final next = value < Duration.zero ? Duration.zero : value;
    if (_crossfade == next) return;
    _crossfade = next;
    _applyGain();
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Sleep timer
  // ---------------------------------------------------------------------------

  /// Pauses playback after [delay], fading out over the last few seconds.
  ///
  /// The countdown is anchored to a wall-clock instant rather than decremented
  /// on each tick, so a throttled timer in the background still wakes up at the
  /// right moment.
  void startSleepTimer(Duration delay) {
    cancelSleepTimer();
    final end = DateTime.now().add(delay);
    _sleepUntil = end;
    _sleepRemaining = delay;
    _sleepTick = Timer.periodic(const Duration(seconds: 1), (_) {
      final left = end.difference(DateTime.now());
      if (left <= Duration.zero) {
        _sleepRemaining = Duration.zero;
        _fireSleepTimer();
        return;
      }
      _sleepRemaining = left;
      notifyListeners();
    });
    notifyListeners();
  }

  /// Stops at the end of the current track instead of at a clock time.
  void sleepAfterTrack() {
    cancelSleepTimer();
    _sleepAtTrackEnd = true;
    notifyListeners();
  }

  void cancelSleepTimer() {
    _sleepTick?.cancel();
    _sleepTick = null;
    _sleepUntil = null;
    _sleepRemaining = null;
    _sleepAtTrackEnd = false;
    // Cancelling mid-fade must give the volume back, otherwise the sheet would
    // report "Off" while the room stayed silent.
    final wasFading = _sleepFade != null;
    _cancelSleepFade();
    if (wasFading) _applyGain();
    notifyListeners();
  }

  void _fireSleepTimer() {
    _sleepTick?.cancel();
    _sleepTick = null;
    _sleepUntil = null;
    _sleepRemaining = Duration.zero;
    _fadeOutAndPause();
    _sleepFiring = true;
    notifyListeners();
  }

  /// Ramps the output level to silence, then pauses and restores it.
  ///
  /// The ramp is deliberately short — three seconds is long enough to feel like
  /// a fade and short enough that a listener who changed their mind can still
  /// catch it before the room goes quiet.
  void _fadeOutAndPause() {
    _cancelSleepFade();
    var step = 0;
    const steps = 20;
    _sleepFade = Timer.periodic(const Duration(milliseconds: 150), (timer) {
      step++;
      _sleepFactor = (1 - step / steps).clamp(0.0, 1.0);
      _appliedVolume = -1;
      _applyGain();
      notifyListeners();
      if (step >= steps) {
        timer.cancel();
        _sleepFade = null;
        _sleepFiring = false;
        _sleepRemaining = null;
        _cancelResume();
        _player.pause();
        _sleepFactor = 1;
        _appliedVolume = -1;
        _applyGain();
        notifyListeners();
      }
    });
  }

  void _cancelSleepFade() {
    _sleepFade?.cancel();
    _sleepFade = null;
    _sleepFiring = false;
    _sleepFactor = 1;
    _appliedVolume = -1;
  }

  /// Toggles shuffle without tearing down the audio source.
  ///
  /// The old implementation rebuilt Aria's order and then called [_load], which
  /// recreated the whole `ConcatenatingAudioSource` and re-resolved the stream
  /// URL. The song that was playing could be lost in the process, so the
  /// current track audibly jumped. Instead we now keep the source alive and
  /// reorder its children with [ConcatenatingAudioSource.move] — the platform
  /// keeps playing the same item while its queue position changes.
  Future<void> setShuffle(bool value) async {
    if (_shuffle == value) return;

    final anchor = current;
    final wasPlaying = _player.playing;
    final resumeAt = _player.position;

    _shuffle = value;
    _rebuildOrder(anchor: anchor);

    final concat = _concat;
    if (anchor == null || _order.isEmpty) {
      _notifyThrottled(immediate: true);
      return;
    }
    // A load that is still running already snapshotted the previous order, so
    // it has to be restarted for the new order to actually be played.
    if (_loading || concat == null || concat.children.length != _order.length) {
      await _load(anchor, position: resumeAt, autoPlay: wasPlaying);
      return;
    }

    _reordering = true;
    var live = <String>[
      for (final child in concat.children)
        child is YtAudioSource ? child.song.id : '',
    ];
    try {
      for (var target = 0; target < _order.length; target++) {
        final desired = _order[target].id;
        final from = live.indexOf(desired);
        if (from < 0 || from == target) continue;
        await concat.move(from, target);
        live = live..insert(target, live.removeAt(from));
      }
      _index = _order.indexWhere((s) => s.id == anchor.id);
      if (_index < 0) _index = 0;
    } catch (e, st) {
      debugPrint('Aria: live reorder failed, reloading: $e\n$st');
      _reordering = false;
      await _load(anchor, position: resumeAt, autoPlay: wasPlaying);
      return;
    } finally {
      _reordering = false;
    }

    if (wasPlaying && !_player.playing) _startPlayback();
    _prefetchNext();
    _notifyThrottled(immediate: true);
  }

  void cycleRepeat() {
    setRepeat(switch (_repeat) {
      RepeatMode.off => RepeatMode.all,
      RepeatMode.all => RepeatMode.one,
      RepeatMode.one => RepeatMode.off,
    });
  }

  /// Sets the repeat mode directly, for callers that already know which one
  /// they want (the media session reports an absolute mode, not a step).
  void setRepeat(RepeatMode mode) {
    _repeat = mode;
    _player.setLoopMode(switch (_repeat) {
      RepeatMode.off => LoopMode.off,
      RepeatMode.all => LoopMode.all,
      RepeatMode.one => LoopMode.one,
    });
    notifyListeners();
  }

  void clearError() {
    if (_error == null) return;
    _error = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _resumeRetry?.cancel();
    _tickThrottle?.cancel();
    _sleepTick?.cancel();
    _sleepFade?.cancel();
    _stateSub?.cancel();
    _positionSub?.cancel();
    _indexSub?.cancel();
    _player.dispose();
    super.dispose();
  }
}
