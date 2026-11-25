import 'dart:async';

import 'package:flutter/services.dart';

import 'player_controller.dart';

/// Keeps the home-screen widget in step with playback.
///
/// The widget is drawn natively from what this pushes, so the payload is kept
/// to the three strings the layout actually shows. Sends are de-duplicated on
/// their value, because [PlayerController] notifies on every position tick.
class AriaWidgetBridge {
  AriaWidgetBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('com.aria.player/widget');

  final MethodChannel _channel;

  PlayerController? _controller;
  VoidCallback? _listener;
  String _signature = '';
  bool _supported = true;

  /// The widget only exists on Android, and the channel is missing everywhere
  /// else; the first failed call is what tells us that.
  bool get isSupported => _supported;

  void attach(PlayerController controller) {
    detach();
    if (!_supported) return;
    _controller = controller;
    _listener = _sync;
    controller.addListener(_listener!);
    _sync();
  }

  void detach() {
    final listener = _listener;
    if (listener != null) _controller?.removeListener(listener);
    _listener = null;
    _controller = null;
  }

  void _sync() {
    final controller = _controller;
    if (controller == null) return;
    final song = controller.current;
    final title = song?.title ?? '';
    final artist = song?.artist ?? '';
    final playing = controller.isPlaying;

    final signature = '$title\u0000$artist\u0000$playing';
    if (signature == _signature) return;
    _signature = signature;

    // A widget that misses one update is not worth an unhandled exception.
    unawaited(
      (title.isEmpty ? clear() : update(title, artist, playing)).catchError((
        Object e,
      ) {
        if (e is MissingPluginException) {
          _supported = false;
          detach();
        }
      }),
    );
  }

  Future<void> update(String title, String artist, bool playing) =>
      _channel.invokeMethod<void>('update', {
        'title': title,
        'artist': artist,
        'playing': playing,
      });

  Future<void> clear() => _channel.invokeMethod<void>('clear');
}
