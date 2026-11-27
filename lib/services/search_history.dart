import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Remembers the terms the user actually searched for, newest first.
///
/// Only deliberate searches are recorded — pressing Enter, tapping a suggestion
/// or opening a result. Every keystroke that the debounce turns into a request
/// is thrown away here, so the list reads like a history instead of a log of
/// half-typed words.
class SearchHistory extends ChangeNotifier {
  SearchHistory({SharedPreferences? prefs}) : _prefs = prefs;

  static const _key = 'aria.searchHistory';
  static const _maxEntries = 10;

  SharedPreferences? _prefs;
  final _entries = <String>[];
  bool _ready = false;

  bool get isReady => _ready;
  List<String> get entries => List.unmodifiable(_entries);
  bool get isEmpty => _entries.isEmpty;

  Future<void> load() async {
    _prefs ??= await SharedPreferences.getInstance();
    _entries
      ..clear()
      ..addAll(_read());
    _ready = true;
    notifyListeners();
  }

  List<String> _read() {
    final raw = _prefs?.getString(_key);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded.whereType<String>().where((e) => e.isNotEmpty).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _write() async {
    await _prefs?.setString(_key, jsonEncode(_entries));
  }

  /// Moves [query] to the top, keeping one row per term regardless of case.
  Future<void> add(String query) async {
    final term = query.trim();
    if (term.isEmpty) return;
    _entries.removeWhere((e) => e.toLowerCase() == term.toLowerCase());
    _entries.insert(0, term);
    if (_entries.length > _maxEntries) {
      _entries.removeRange(_maxEntries, _entries.length);
    }
    notifyListeners();
    await _write();
  }

  Future<void> remove(String query) async {
    final removed = _entries.length;
    _entries.removeWhere((e) => e.toLowerCase() == query.trim().toLowerCase());
    if (_entries.length == removed) return;
    notifyListeners();
    await _write();
  }

  Future<void> clear() async {
    if (_entries.isEmpty) return;
    _entries.clear();
    notifyListeners();
    await _write();
  }
}
