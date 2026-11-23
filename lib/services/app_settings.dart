import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

import 'regions.dart';

/// User preferences that should survive a relaunch.
class AppSettings extends ChangeNotifier {
  static const _themeKey = 'aria.themeMode';
  static const _regionKey = 'aria.region';
  static const _regionAutoKey = 'aria.regionAuto';
  static const _languageKey = 'aria.language';
  static const _languageAutoKey = 'aria.languageAuto';
  static const _lyricsScriptKey = 'aria.lyricsScript';

  SharedPreferences? _prefs;
  ThemeMode _themeMode = ThemeMode.system;
  String _region = 'US';
  bool _regionAuto = true;
  String _language = 'en';
  bool _languageAuto = true;
  String _lyricsScript = 'auto';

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
    notifyListeners();
  }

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
}
