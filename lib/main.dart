import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

import 'services/app_settings.dart';
import 'services/aria_audio_handler.dart';
import 'services/aria_media_library.dart';
import 'services/download_manager.dart';
import 'services/download_store.dart';
import 'services/equalizer_service.dart';
import 'services/listen_stats.dart';
import 'services/local_importer.dart';
import 'services/local_library.dart';
import 'services/regions.dart';
import 'services/yt_music_api.dart';
import 'services/library_store.dart';
import 'services/player_controller.dart';
import 'services/playback_memory.dart';
import 'services/scrobble_service.dart';
import 'services/search_history.dart';
import 'services/search_router.dart';
import 'services/taste_profile.dart';
import 'services/widget_bridge.dart';
import 'ui/apple_theme.dart';
import 'ui/root_shell.dart';

/// The app's single media session handler.
///
/// Null when the platform refused to start the service, which only happens on
/// desktop and web; playback itself still works there, just without the
/// notification, lock screen and Android Auto.
AriaAudioHandler? ariaHandler;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Release builds draw Flutter's grey box for any error inside build, which
  // reads as a dead screen. Say what happened instead.
  ErrorWidget.builder = (details) => _BuildFailure(details: details);

  // One media session for the whole app. The handler is created here, before
  // the first frame, because Android binds the service early; it stays inert
  // until [_AriaAppState] hands it the player.
  try {
    ariaHandler = await AudioService.init<AriaAudioHandler>(
      builder: AriaAudioHandler.new,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.aria.player.playback',
        androidNotificationChannelName: 'Playback',
        // Pausing used to leave the foreground state and drop the wake lock,
        // which let Android freeze or kill the process the moment playback
        // stopped — for instance while another app held audio focus with the
        // screen off. Staying foreground keeps the session alive so the track
        // can resume. `androidNotificationOngoing` has to stay false: it only
        // works together with stopping the foreground on pause.
        androidStopForegroundOnPause: false,
        preloadArtwork: true,
      ),
    ).timeout(const Duration(seconds: 5));
  } catch (e) {
    debugPrint('Background audio unavailable: $e');
  }

  // Declares the app as a music player to the platform. Without this the
  // Android audio attributes and the iOS session category are only guessed at
  // from `just_audio`'s lazy default, and an interruption (a video in another
  // app, a phone call) is not reported back reliably enough to resume.
  //
  // `androidWillPauseWhenDucked` turns a momentary duck into a plain pause, so
  // a notification sound or a navigation prompt becomes a clean stop-and-go
  // instead of a half-volume track that then has to be un-ducked.
  try {
    final session = await AudioSession.instance;
    await session.configure(
      const AudioSessionConfiguration.music().copyWith(
        androidWillPauseWhenDucked: true,
      ),
    );
  } catch (e) {
    debugPrint('Audio session unavailable: $e');
  }

  // Resolving the market before the first frame stops Home from fetching one
  // set of charts and instantly discarding it for another.
  final settings = AppSettings();
  await settings.load(
    deviceRegion: deviceRegion(),
    deviceLanguage: deviceLanguage(),
  );

  runApp(AriaApp(settings: settings));
}

/// Shown wherever a widget fails to build in release mode.
class _BuildFailure extends StatelessWidget {
  const _BuildFailure({required this.details});

  final FlutterErrorDetails details;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xFF1C1C1E),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  CupertinoIcons.exclamationmark_triangle,
                  color: Color(0xFFEB5545),
                  size: 30,
                ),
                const SizedBox(height: 12),
                const Text(
                  'This screen could not be drawn',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Color(0xFFF2F2F7),
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    decoration: TextDecoration.none,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  details.exceptionAsString(),
                  textAlign: TextAlign.center,
                  maxLines: 6,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF8E8E93),
                    fontSize: 12,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The device's own market, used whenever the user has not pinned one.
String deviceRegion() {
  final code = WidgetsBinding.instance.platformDispatcher.locale.countryCode;
  if (code == null || code.isEmpty) return 'US';
  final upper = code.toUpperCase();
  // Only trust markets YouTube actually publishes charts for.
  final known = ariaRegions.any((entry) => entry.$1 == upper);
  return known ? upper : 'US';
}

/// The device's own language, kept only when YouTube Music supports it.
String deviceLanguage() {
  final code = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
  final lower = code.toLowerCase();
  final known = ariaLanguages.any((entry) => entry.$1 == lower);
  return known ? lower : 'en';
}

class AriaApp extends StatefulWidget {
  const AriaApp({super.key, required this.settings});

  final AppSettings settings;

  @override
  State<AriaApp> createState() => _AriaAppState();
}

class _AriaAppState extends State<AriaApp> with WidgetsBindingObserver {
  late final AppSettings _settings;
  late final LibraryStore _library;
  late final YtMusicApi _api;
  late final PlayerController _player;
  late final ListenStats _stats;
  late final DownloadStore _downloads;
  late final DownloadManager _downloadManager;
  late final LocalLibrary _local;
  late final ScrobbleService _scrobbler;
  late final SearchHistory _searchHistory;
  late final EqualizerService _equalizer;
  late final AriaWidgetBridge _widget;
  late final PlaybackMemory _playback;
  late Brightness _platformBrightness;

  AudioPlayer _makeAudioPlayer() => AudioPlayer(handleInterruptions: false);

  /// Platform interruptions (a call, a video in another app) are handled by
  /// [PlayerController] instead of `just_audio`, which forgets the resume
  /// intent as soon as anything pauses the player and never resumes after a
  /// permanent focus loss.
  StreamSubscription<AudioInterruptionEvent>? _interruptions;
  StreamSubscription<void>? _noisy;

  Future<void> _listenToSession() async {
    try {
      final session = await AudioSession.instance;
      _interruptions ??= session.interruptionEventStream.listen(
        _player.handleInterruption,
      );
      // With `handleInterruptions: false` `just_audio` also stopped pausing on
      // an unplugged headset, so Aria has to do it itself.
      _noisy ??= session.becomingNoisyEventStream.listen((_) {
        if (_player.isPlaying) unawaited(_player.toggle());
      });
    } catch (e) {
      debugPrint('Audio interruption listener unavailable: $e');
    }
  }

  /// A failed load is surfaced by [PlayerController]; with no equalizer
  /// attached there is nothing to rebuild, so only the UI state changes.
  Future<void> _onLoadError(Object error) async {
    if (_equalizer.isSupported) {
      _equalizer.markUnsupported(error);
      if (mounted) setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    _settings = widget.settings..syncDeviceRegion(deviceRegion());
    _library = LibraryStore()..load();
    _api = YtMusicApi(country: _settings.region, language: _settings.language);
    _downloads = DownloadStore();
    _local = LocalLibrary();
    _playback = PlaybackMemory();
    _downloadManager = DownloadManager(
      store: _downloads,
      resolveUrl: (song, {force = false}) => _api.streamUrl(song, force: force),
    )..init();
    // The equalizer is never attached to the player: on some devices its
    // activation throws before the audio source is loaded, which would leave
    // playback stuck at 0:00. It stays off until a safe native probe exists.
    _equalizer = EqualizerService(settings: _settings);
    _player = PlayerController(
      api: _api,
      player: _makeAudioPlayer(),
      speed: _settings.playbackSpeed,
      crossfade: _settings.crossfade,
      // Asked per track, so a finished download is used from the next load on.
      // Imported files come from device storage and are played in place.
      localPath: (song) =>
          _downloadManager.readyPath(song) ?? _local.pathOf(song),
      onLoadError: (error) => _onLoadError(error),
    )..bind();
    // Interruptions arrive through the audio session, which only resolves
    // asynchronously, so this cannot be a plain field initialiser.
    unawaited(_listenToSession());
    // The session is remembered on every track change, so the mini player can
    // reappear with the last queue after the app was closed.
    _player.onTrackChanged = _savePlayback;
    // The media session mirrors the player; it is attached only once the
    // player exists, and the stores it browses are already constructed.
    ariaHandler?.attach(
      _player,
      AriaStoreLibrary(library: _library, downloads: _downloads, api: _api),
    );
    // The home-screen widget is drawn natively, so it only needs the text it
    // shows and the transport state.
    _widget = AriaWidgetBridge()..attach(_player);
    // The bands only exist once the audio platform is up, which happens on the
    // first load, so this resolves later than initState returns.
    _equalizer.start();
    // The last session comes back paused, so the mini player is there without
    // starting audio the moment the app opens.
    unawaited(_restorePlayback());
    // A file picked in an earlier run can be moved or deleted before the next
    // one, so the saved rows are pruned against the disk once they are decoded.
    _local.load().then((_) {
      if (!mounted) return;
      LocalImporter.prune(_local);
    });
    _stats = ListenStats();
    _searchHistory = SearchHistory()..load();
    // The service only observes: it never changes what the history records.
    _scrobbler = ScrobbleService(settings: _settings, stats: _stats);
    _library.addListener(_syncTaste);
    _syncTaste();
    _settings.addListener(_syncRegion);
    _settings.addListener(_syncPlayback);
    // The history is rebuilt from the player's own ticks, so it only needs a
    // handle on it, not a copy of its state.
    _stats.load().then((_) {
      if (!mounted) return;
      _stats.attach(
        player: _player,
        current: () => _player.current,
        position: () => _player.position,
        playing: () => _player.isPlaying,
      );
      // Started after the history is attached so a listen that arrives during
      // the first tick is still reported.
      _scrobbler.start(_player, () => _player.current);
    });
    _platformBrightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    WidgetsBinding.instance.addObserver(this);
  }

  /// Writes the current session so the next launch can put it back.
  void _savePlayback() {
    unawaited(_playback.save(_player.snapshot()));
  }

  Future<void> _restorePlayback() async {
    final saved = await _playback.load();
    if (!mounted || saved == null) return;
    // A track picked while the row was still being read wins.
    if (_player.hasQueue) return;
    try {
      await _player.restore(saved);
    } catch (error) {
      // A stream that has since expired must not block the launch.
      debugPrint('Aria: could not restore the last session: $error');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Written on the way out, because the position at close time is what the
    // resume is expected to use.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _savePlayback();
    }
    // Coming back to the foreground is the only signal that a permanent focus
    // loss is over: the other app never tells Android it is done, so a pending
    // resume has to be retried here.
    if (state == AppLifecycleState.resumed) {
      _player.resumeAfterInterruption();
    }
  }

  /// Playback preferences are owned by [AppSettings] but consumed by the
  /// player, so a change in Settings has to reach the audio session live.
  void _syncPlayback() {
    if (_player.playbackSpeed != _settings.playbackSpeed) {
      _player.setSpeed(_settings.playbackSpeed);
    }
    if (_player.crossfade != _settings.crossfade) {
      _player.setCrossfade(_settings.crossfade);
    }
  }

  void _syncRegion() {
    final want = _settings.regionAuto ? deviceRegion() : _settings.region;
    if (_api.country != want) _api.country = want;
    final lang = _settings.languageAuto ? deviceLanguage() : _settings.language;
    if (_api.language != lang) _api.language = lang;
  }

  /// Keeps the discovery seeds current. Rebuilding the profile is cheap, and
  /// Home only refetches when the resulting signature actually changed.
  void _syncTaste() {
    _api.taste = TasteProfile.from(
      favourites: _library.favourites,
      recents: _library.recents,
    );
  }

  @override
  void dispose() {
    _settings.removeListener(_syncRegion);
    _settings.removeListener(_syncPlayback);
    _library.removeListener(_syncTaste);
    WidgetsBinding.instance.removeObserver(this);
    _interruptions?.cancel();
    _noisy?.cancel();
    // Detached before the player goes away so neither keeps a dead listener.
    _widget.detach();
    ariaHandler?.detach();
    // Final position, in case the lifecycle callback never ran.
    _savePlayback();
    // The controller is provided by value, so its lifetime is this state's.
    _player.dispose();
    _equalizer.dispose();
    _downloadManager.dispose();
    _downloads.dispose();
    _local.dispose();
    _stats.dispose();
    _scrobbler.dispose();
    _searchHistory.dispose();
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    setState(() {
      _platformBrightness =
          WidgetsBinding.instance.platformDispatcher.platformBrightness;
    });
  }

  Brightness get _effectiveBrightness => switch (_settings.themeMode) {
    ThemeMode.light => Brightness.light,
    ThemeMode.dark => Brightness.dark,
    ThemeMode.system => _platformBrightness,
  };

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AppSettings>.value(value: _settings),
        ChangeNotifierProvider<LibraryStore>.value(value: _library),
        ChangeNotifierProvider<ListenStats>.value(value: _stats),
        ChangeNotifierProvider<DownloadStore>.value(value: _downloads),
        ChangeNotifierProvider<LocalLibrary>.value(value: _local),
        Provider<DownloadManager>.value(value: _downloadManager),
        Provider<YtMusicApi>.value(value: _api),
        Provider<ScrobbleService>.value(value: _scrobbler),
        ChangeNotifierProvider<EqualizerService>.value(value: _equalizer),
        ChangeNotifierProvider<SearchHistory>.value(value: _searchHistory),
        ChangeNotifierProvider<SearchRouter>(create: (_) => SearchRouter()),
        ChangeNotifierProvider<PlayerController>.value(value: _player),
      ],
      child: Consumer<AppSettings>(
        builder: (context, settings, _) => CupertinoApp(
          title: 'Apple Music',
          debugShowCheckedModeBanner: false,
          theme: _effectiveBrightness == Brightness.dark
              ? AriaTheme.dark()
              : AriaTheme.light(),
          home: const RootShell(),
        ),
      ),
    );
  }
}
