import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

import 'playback_clock.dart';
import 'regions.dart';

/// User preferences that should survive a relaunch.
class AppSettings extends ChangeNotifier {
  static const _themeKey = 'aria.themeMode';
  static const _regionKey = 'aria.region';
  static const _regionAutoKey = 'aria.regionAuto';
  static const _languageKey = 'aria.language';
  static const _languageAutoKey = 'aria.languageAuto';
  static const _lyricsScriptKey = 'aria.lyricsScript';
  static const _lyricsOffsetKey = 'aria.lyricsOffset';
  static const _lyricsTranslationKey = 'aria.lyricsTranslation';
  static const _lyricsRomanizationKey = 'aria.lyricsRomanization';
  static const _playbackSpeedKey = 'aria.playbackSpeed';
  static const _crossfadeKey = 'aria.crossfade';
  static const _scrobbleNowPlayingKey = 'aria.scrobbleNowPlaying';
  static const _listenBrainzKey = 'aria.scrobbleListenBrainz';
  static const _listenBrainzTokenKey = 'aria.scrobbleListenBrainzToken';
  static const _lastfmKey = 'aria.scrobbleLastfm';
  static const _lastfmApiKeyPref = 'aria.scrobbleLastfmKey';
  static const _lastfmSecretPref = 'aria.scrobbleLastfmSecret';
  static const _lastfmSessionPref = 'aria.scrobbleLastfmSession';
  static const _videoEnabledKey = 'aria.video';
  static const _subtitlesKey = 'aria.subtitles';
  static const _equalizerKey = 'aria.equalizer';
  static const _equalizerGainsKey = 'aria.equalizerGains';

  SharedPreferences? _prefs;
  ThemeMode _themeMode = ThemeMode.system;
  String _region = 'US';
  bool _regionAuto = true;
  String _language = 'en';
  bool _languageAuto = true;
  String _lyricsScript = 'auto';
  int _lyricsOffsetMs = 0;
  String _lyricsTranslation = '';
  bool _lyricsRomanization = false;
  double _playbackSpeed = 1;
  int _crossfadeSeconds = 0;
  bool _scrobbleNowPlaying = true;
  bool _listenBrainzEnabled = false;
  String _listenBrainzToken = '';
  bool _lastfmEnabled = false;
  String _lastfmApiKey = '';
  String _lastfmSecret = '';
  String _lastfmSession = '';
  bool _videoEnabled = false;
  bool _subtitlesEnabled = true;
  bool _equalizerEnabled = false;
  List<double> _equalizerGains = const <double>[];

  ThemeMode get themeMode => _themeMode;

  /// Two-letter market used for charts and search ranking.
  String get region => _region;

  /// When true the region tracks the device locale instead of [_region].
  bool get regionAuto => _regionAuto;

  /// Two-letter UI and catalogue language.
  String get language => _language;

  /// When true the language tracks the device locale instead of [_language].
  bool get languageAuto => _languageAuto;

  /// How Mandarin lyrics are written: `auto`, `simplified` or `traditional`.
  String get lyricsScript => _lyricsScript;

  /// Shifts the lyric timeline against the audio, in milliseconds.
  ///
  /// Streams and official uploads are often cut a beat off from the lyric file
  /// the community timed, so this is a per-listener correction rather than a
  /// per-track one: it is a habit ("my ears want it a hair early"), not data.
  int get lyricsOffsetMs => _lyricsOffsetMs;

  Duration get lyricsOffset => Duration(milliseconds: _lyricsOffsetMs);

  /// Language to translate lyrics into; empty leaves the words alone.
  String get lyricsTranslation => _lyricsTranslation;

  /// Whether to spell out lyrics written in another script, e.g. romaji.
  bool get lyricsRomanization => _lyricsRomanization;

  /// True when the lyrics pane should ask the network for anything.
  bool get wantsLyricsExtras =>
      _lyricsTranslation.isNotEmpty || _lyricsRomanization;

  /// Playback rate, remembered across sessions.
  double get playbackSpeed => _playbackSpeed;

  /// Seconds of volume ramp at each end of a track. Zero turns it off.
  int get crossfadeSeconds => _crossfadeSeconds;

  Duration get crossfade => Duration(seconds: _crossfadeSeconds);

  /// Whether a track reports itself as playing the moment it starts.
  ///
  /// Separate from the finished listen: some listeners want their history
  /// filled without broadcasting what they are doing right now.
  bool get scrobbleNowPlaying => _scrobbleNowPlaying;

  bool get listenBrainzEnabled =>
      _listenBrainzEnabled && listenBrainzToken.isNotEmpty;

  String get listenBrainzToken => _listenBrainzToken.trim();

  bool get lastfmEnabled => _lastfmEnabled && lastfmSession.isNotEmpty;

  String get lastfmApiKey => _lastfmApiKey.trim();

  String get lastfmSecret => _lastfmSecret.trim();

  String get lastfmSession => _lastfmSession.trim();

  /// True when at least one service will accept a listen.
  bool get hasScrobbler => listenBrainzEnabled || lastfmEnabled;

  /// Whether the player shows the music video instead of the cover art.
  ///
  /// Off by default: most listeners want audio, and the video stream costs
  /// several times the bandwidth of the audio one.
  bool get videoEnabled => _videoEnabled;

  /// Whether captions are fetched and drawn over the video.
  bool get subtitlesEnabled => _subtitlesEnabled;

  /// Whether the equalizer is switched on. Off by default: a flat response is
  /// what the mastering engineer signed off on.
  bool get equalizerEnabled => _equalizerEnabled;

  /// Saved gain per band in decibels, in the order the device reports its
  /// bands. Shorter than the device's band count on a first run or after a
  /// device change; the missing bands start flat.
  List<double> get equalizerGains => List<double>.unmodifiable(_equalizerGains);

  /// Short summary for the Settings row.
  String get scrobblerLabel {
    final parts = <String>[
      if (listenBrainzEnabled) 'ListenBrainz',
      if (lastfmEnabled) 'Last.fm',
    ];
    return parts.isEmpty ? 'Off' : parts.join(' · ');
  }

  Future<void> load({String? deviceRegion, String? deviceLanguage}) async {
    _prefs ??= await SharedPreferences.getInstance();
    final raw = _prefs?.getString(_themeKey);
    _themeMode = switch (raw) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    _regionAuto = _prefs?.getBool(_regionAutoKey) ?? true;
    final saved = _prefs?.getString(_regionKey);
    _region = _regionAuto
        ? (deviceRegion ?? saved ?? 'US')
        : (saved != null && saved.isNotEmpty ? saved : (deviceRegion ?? 'US'));

    _languageAuto = _prefs?.getBool(_languageAutoKey) ?? true;
    final savedLanguage = _prefs?.getString(_languageKey);
    _language = _languageAuto
        ? (deviceLanguage ?? regionLanguage(_region))
        : (savedLanguage != null && savedLanguage.isNotEmpty
              ? savedLanguage
              : regionLanguage(_region));
    _lyricsScript = _prefs?.getString(_lyricsScriptKey) ?? 'auto';
    _lyricsOffsetMs = _prefs?.getInt(_lyricsOffsetKey) ?? 0;
    _lyricsTranslation = _prefs?.getString(_lyricsTranslationKey) ?? '';
    _lyricsRomanization = _prefs?.getBool(_lyricsRomanizationKey) ?? false;
    _playbackSpeed = (_prefs?.getDouble(_playbackSpeedKey) ?? 1).clamp(
      0.5,
      2.0,
    );
    _crossfadeSeconds = (_prefs?.getInt(_crossfadeKey) ?? 0).clamp(0, 12);
    _scrobbleNowPlaying = _prefs?.getBool(_scrobbleNowPlayingKey) ?? true;
    _listenBrainzToken = _prefs?.getString(_listenBrainzTokenKey) ?? '';
    _listenBrainzEnabled =
        (_prefs?.getBool(_listenBrainzKey) ?? false) &&
        _listenBrainzToken.isNotEmpty;
    _lastfmApiKey = _prefs?.getString(_lastfmApiKeyPref) ?? '';
    _lastfmSecret = _prefs?.getString(_lastfmSecretPref) ?? '';
    _lastfmSession = _prefs?.getString(_lastfmSessionPref) ?? '';
    _lastfmEnabled =
        (_prefs?.getBool(_lastfmKey) ?? false) && _lastfmSession.isNotEmpty;
    _videoEnabled = _prefs?.getBool(_videoEnabledKey) ?? false;
    _subtitlesEnabled = _prefs?.getBool(_subtitlesKey) ?? true;
    _equalizerEnabled = _prefs?.getBool(_equalizerKey) ?? false;
    _equalizerGains = _decodeGains(_prefs?.getString(_equalizerGainsKey));
    notifyListeners();
  }

  /// The gains are a plain comma-separated list of decibels, which keeps the
  /// stored value readable and survives a band count that differs per device.
  static List<double> _decodeGains(String? raw) {
    if (raw == null || raw.isEmpty) return const <double>[];
    final gains = <double>[];
    for (final part in raw.split(',')) {
      final value = double.tryParse(part.trim());
      if (value == null || value.isNaN || value.isInfinite) {
        return const <double>[];
      }
      gains.add(value);
    }
    return List<double>.unmodifiable(gains);
  }

  static String _encodeGains(List<double> gains) =>
      gains.map((g) => g.toStringAsFixed(1)).join(',');

  /// Keeps the stored market in step with the device while automatic is on.
  void syncDeviceRegion(String deviceRegion) {
    if (!_regionAuto || _region == deviceRegion) return;
    _region = deviceRegion;
    // A market change also moves the default language, but never overrides a
    // language the listener chose by hand.
    if (_languageAuto) _language = regionLanguage(deviceRegion);
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setString(_themeKey, mode.name);
  }

  /// Explicitly picks a market, which also turns automatic detection off.
  Future<void> setRegion(String code) async {
    final next = code.toUpperCase();
    if (_region == next && !_regionAuto) return;
    _region = next;
    _regionAuto = false;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setString(_regionKey, next);
    await _prefs?.setBool(_regionAutoKey, false);
  }

  /// Hands control back to the device locale, applying [deviceRegion] now.
  Future<void> setRegionAuto({String? deviceRegion}) async {
    if (_regionAuto) return;
    _regionAuto = true;
    if (deviceRegion != null && deviceRegion.isNotEmpty) {
      _region = deviceRegion;
    }
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setBool(_regionAutoKey, true);
  }

  /// Explicitly picks a language, which also turns automatic detection off.
  Future<void> setLanguage(String code) async {
    final next = code.toLowerCase();
    if (_language == next && !_languageAuto) return;
    _language = next;
    _languageAuto = false;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setString(_languageKey, next);
    await _prefs?.setBool(_languageAutoKey, false);
  }

  /// Hands language control back to the device locale.
  Future<void> setLanguageAuto({String? deviceLanguage}) async {
    if (_languageAuto) return;
    _languageAuto = true;
    _language = deviceLanguage ?? regionLanguage(_region);
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setBool(_languageAutoKey, true);
    await _prefs?.remove(_languageKey);
  }

  String get themeLabel => switch (_themeMode) {
    ThemeMode.system => 'Match System',
    ThemeMode.light => 'Light',
    ThemeMode.dark => 'Dark',
  };

  /// Picks how Mandarin lyrics are written, or hands the choice to the market.
  Future<void> setLyricsScript(String value) async {
    if (_lyricsScript == value) return;
    _lyricsScript = value;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setString(_lyricsScriptKey, value);
  }

  String get regionLabel =>
      _regionAuto ? 'Automatic · ${regionName(_region)}' : regionName(_region);
  String get languageLabel => _languageAuto
      ? 'Automatic · ${languageName(_language)}'
      : languageName(_language);

  String get lyricsScriptLabel => switch (_lyricsScript) {
    'simplified' => 'Simplified',
    'traditional' => 'Traditional',
    _ => 'Automatic',
  };

  /// Nudges the lyric timeline. Values are clamped to ±10s because beyond that
  /// the lyric file is simply for a different recording.
  Future<void> setLyricsOffset(int milliseconds) async {
    final next = milliseconds.clamp(-10000, 10000);
    if (_lyricsOffsetMs == next) return;
    _lyricsOffsetMs = next;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setInt(_lyricsOffsetKey, next);
  }

  /// Written the way a stopwatch reads, e.g. `+0.5s` or `−1.2s`.
  String get lyricsOffsetLabel {
    if (_lyricsOffsetMs == 0) return 'None';
    final sign = _lyricsOffsetMs > 0 ? '+' : '−';
    final tenths = (_lyricsOffsetMs.abs() / 100).round();
    return '$sign${(tenths / 10).toStringAsFixed(1)}s';
  }

  /// Picks the language lyrics are translated into, or turns translation off.
  Future<void> setLyricsTranslation(String code) async {
    final next = code.toLowerCase();
    if (_lyricsTranslation == next) return;
    _lyricsTranslation = next;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setString(_lyricsTranslationKey, next);
  }

  Future<void> setLyricsRomanization(bool value) async {
    if (_lyricsRomanization == value) return;
    _lyricsRomanization = value;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setBool(_lyricsRomanizationKey, value);
  }

  String get lyricsTranslationLabel =>
      _lyricsTranslation.isEmpty ? 'Off' : languageName(_lyricsTranslation);

  String get lyricsRomanizationLabel => _lyricsRomanization ? 'On' : 'Off';

  /// One-line summary for the settings row: translation first, then
  /// romanisation, so a tap's effect is visible without opening the sheet.
  String get lyricsExtrasLabel {
    final parts = <String>[
      if (_lyricsTranslation.isNotEmpty) languageName(_lyricsTranslation),
      if (_lyricsRomanization) 'Romanized',
    ];
    return parts.isEmpty ? 'Original' : parts.join(' · ');
  }

  /// Sets the playback rate. Clamped to the range the release builds offer so a
  /// hand-edited preference cannot land the player on a rate it cannot resume.
  Future<void> setPlaybackSpeed(double value) async {
    final next = value.clamp(0.5, 2.0);
    if (_playbackSpeed == next) return;
    _playbackSpeed = next;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setDouble(_playbackSpeedKey, next);
  }

  String get playbackSpeedLabel => speedLabel(_playbackSpeed);

  /// Sets the crossfade length in seconds; zero turns the ramp off.
  Future<void> setCrossfadeSeconds(int value) async {
    final next = value.clamp(0, 12);
    if (_crossfadeSeconds == next) return;
    _crossfadeSeconds = next;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setInt(_crossfadeKey, next);
  }

  String get crossfadeLabel =>
      _crossfadeSeconds == 0 ? 'Off' : '${_crossfadeSeconds}s';

  /// Switches the player between cover art and the music video.
  Future<void> setVideoEnabled(bool value) async {
    if (_videoEnabled == value) return;
    _videoEnabled = value;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setBool(_videoEnabledKey, value);
  }

  Future<void> setSubtitlesEnabled(bool value) async {
    if (_subtitlesEnabled == value) return;
    _subtitlesEnabled = value;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setBool(_subtitlesKey, value);
  }

  /// Turns the equalizer on or off. The gains are kept while it is off, so
  /// switching back restores the curve the listener dialled in.
  Future<void> setEqualizerEnabled(bool value) async {
    if (_equalizerEnabled == value) return;
    _equalizerEnabled = value;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setBool(_equalizerKey, value);
  }

  /// Stores the whole curve. Only the band values are kept; the device's band
  /// count is re-read on every launch.
  Future<void> setEqualizerGains(List<double> gains) async {
    if (_equalizerGains.length == gains.length) {
      var same = true;
      for (var i = 0; i < gains.length; i++) {
        if ((_equalizerGains[i] - gains[i]).abs() > 0.001) {
          same = false;
          break;
        }
      }
      if (same) return;
    }
    _equalizerGains = List<double>.unmodifiable(gains);
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setString(_equalizerGainsKey, _encodeGains(_equalizerGains));
  }

  /// Turns the "now playing" broadcast on or off for every service at once.
  Future<void> setScrobbleNowPlaying(bool value) async {
    if (_scrobbleNowPlaying == value) return;
    _scrobbleNowPlaying = value;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setBool(_scrobbleNowPlayingKey, value);
  }

  /// Stores the ListenBrainz user token. An empty token also switches the
  /// service off, because the toggle means nothing without one.
  Future<void> setListenBrainzToken(String token) async {
    final next = token.trim();
    if (_listenBrainzToken == next) return;
    _listenBrainzToken = next;
    if (next.isEmpty) _listenBrainzEnabled = false;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setString(_listenBrainzTokenKey, next);
    if (next.isEmpty) await _prefs?.setBool(_listenBrainzKey, false);
  }

  /// Enables or disables ListenBrainz. Enabling without a token is refused so
  /// the row cannot claim a connection that does not exist.
  Future<void> setListenBrainzEnabled(bool value) async {
    final next = value && _listenBrainzToken.isNotEmpty;
    if (_listenBrainzEnabled == next) return;
    _listenBrainzEnabled = next;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setBool(_listenBrainzKey, next);
  }

  /// Stores the application key and shared secret Last.fm issued for this app.
  /// Both are needed before an account can be connected.
  Future<void> setLastfmCredentials({
    required String apiKey,
    required String secret,
  }) async {
    final key = apiKey.trim();
    final shared = secret.trim();
    if (_lastfmApiKey == key && _lastfmSecret == shared) return;
    _lastfmApiKey = key;
    _lastfmSecret = shared;
    if (key.isEmpty || shared.isEmpty) _lastfmEnabled = false;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setString(_lastfmApiKeyPref, key);
    await _prefs?.setString(_lastfmSecretPref, shared);
    if (key.isEmpty || shared.isEmpty) {
      await _prefs?.setBool(_lastfmKey, false);
    }
  }

  /// Stores the session key handed back by `auth.getSession`.
  Future<void> setLastfmSession(String session) async {
    final next = session.trim();
    if (_lastfmSession == next) return;
    _lastfmSession = next;
    if (next.isEmpty) _lastfmEnabled = false;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setString(_lastfmSessionPref, next);
    if (next.isEmpty) await _prefs?.setBool(_lastfmKey, false);
  }

  Future<void> setLastfmEnabled(bool value) async {
    final next = value && _lastfmSession.isNotEmpty;
    if (_lastfmEnabled == next) return;
    _lastfmEnabled = next;
    notifyListeners();
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs?.setBool(_lastfmKey, next);
  }
}
