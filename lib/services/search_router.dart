import 'package:flutter/foundation.dart';

/// Carries "look this up in Search" requests from anywhere in the app to the
/// Search tab.
///
/// Artist names and album-level lookups used to open a detail route, which
/// either loaded forever or came up empty for channels that are not real
/// artists. Sending the name to Search instead always produces something the
/// listener can act on, and keeps every result one tap away from playback.
class SearchRouter extends ChangeNotifier {
  String? _query;

  /// The most recent query, or `null` when nothing has been requested yet.
  String? get query => _query;

  /// Bumped on every request so the same name can be requested twice.
  int get requestId => _requestId;
  int _requestId = 0;

  void searchFor(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    _query = trimmed;
    _requestId++;
    notifyListeners();
  }
}
