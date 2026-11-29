import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import 'app_settings.dart';

/// The named curves the sheet offers. [custom] is never applied directly; it is
/// what the sliders report once the listener has moved away from a preset.
enum EqualizerPreset { flat, bass, vocal, treble, custom }

String equalizerPresetLabel(EqualizerPreset preset) => switch (preset) {
  EqualizerPreset.flat => 'Flat',
  EqualizerPreset.bass => 'Bass',
  EqualizerPreset.vocal => 'Vocal',
  EqualizerPreset.treble => 'Treble',
  EqualizerPreset.custom => 'Custom',
};

/// True on the only platform where `just_audio` can drive a system equalizer.
///
/// Mirrors the gate inside `just_audio` itself, so the app never offers a
/// control the audio pipeline cannot honour.
bool get equalizerSupported => !kIsWeb && Platform.isAndroid;

/// One frequency band as the device reports it.
///
/// Only what the UI needs is kept: the platform index for writing gains back,
/// and the centre frequency for labelling and for placing the band on a
/// preset's curve.
class EqualizerBand {
  const EqualizerBand({required this.index, required this.centerFrequency});

  final int index;
  final double centerFrequency;
}

/// Short axis label for a band, e.g. `60`, `230`, `1k`, `14k`.
///
/// The unit is left off because every band on the axis shares it.
String equalizerBandLabel(double hz) {
  if (hz >= 1000) {
    final k = hz / 1000;
    final text = k >= 10 ? k.toStringAsFixed(0) : k.toStringAsFixed(1);
    return '${text.endsWith('.0') ? text.substring(0, text.length - 2) : text}k';
  }
  return hz.round().toString();
}

/// Signed gain label, e.g. `+9`, `0`, `−3.5`.
String equalizerGainLabel(double db) {
  final rounded = (db * 10).roundToDouble() / 10;
  if (rounded == 0) return '0';
  final sign = rounded > 0 ? '+' : '−';
  final magnitude = rounded.abs();
  final text = magnitude % 1 == 0
      ? magnitude.toStringAsFixed(0)
      : magnitude.toStringAsFixed(1);
  return '$sign$text';
}

/// Maps a centre frequency onto a 0..1 position on a log scale.
///
/// A preset is then one formula over that position instead of a table that
/// would have to be redrawn for every band count Android reports (five on most
/// phones, sometimes four or ten).
double _logPosition(double hz) {
  const low = 31.25;
  const high = 16000.0;
  if (hz <= low) return 0;
  if (hz >= high) return 1;
  return (math.log(hz / low) / math.log(high / low)).clamp(0.0, 1.0);
}

double _roundGain(double db) => (db * 10).roundToDouble() / 10;

/// The gain in decibels [preset] wants for a band sitting at [position]
/// (0 = lowest octave, 1 = highest).
///
/// Pure, so the shapes can be checked without an audio device.
double presetGain(EqualizerPreset preset, double position) {
  final p = position.clamp(0.0, 1.0);
  return switch (preset) {
    EqualizerPreset.flat || EqualizerPreset.custom => 0,
    // A straight tilt: +9 dB at the bottom, −9 dB at the top.
    EqualizerPreset.bass => 9 * (1 - 2 * p),
    EqualizerPreset.treble => 9 * (2 * p - 1),
    // A bump around 1 kHz with the sub-bass pulled back so the voice is not
    // fighting the kick drum.
    EqualizerPreset.vocal => _vocalGain(p),
  };
}

double _vocalGain(double p) {
  final d = (p - 0.55) / 0.22;
  return 8 * math.exp(-d * d) - 3 * (1 - p);
}

/// The full curve for [preset], clamped to what the device accepts.
List<double> presetCurve(
  EqualizerPreset preset,
  List<EqualizerBand> bands, {
  double minDecibels = -15,
  double maxDecibels = 15,
}) {
  return <double>[
    for (final band in bands)
      _roundGain(
        presetGain(
          preset,
          _logPosition(band.centerFrequency),
        ).clamp(minDecibels, maxDecibels),
      ),
  ];
}

/// Which preset [gains] most closely matches, or [EqualizerPreset.custom].
///
/// A small tolerance keeps a curve that was merely stored and reloaded (and so
/// rounded through a string) from reading as hand-made.
EqualizerPreset presetOf(
  List<double> gains,
  List<EqualizerBand> bands, {
  double minDecibels = -15,
  double maxDecibels = 15,
  double tolerance = 0.6,
}) {
  if (gains.isEmpty || gains.length != bands.length) {
    return EqualizerPreset.flat;
  }
  for (final preset in const <EqualizerPreset>[
    EqualizerPreset.flat,
    EqualizerPreset.bass,
    EqualizerPreset.vocal,
    EqualizerPreset.treble,
  ]) {
    final curve = presetCurve(
      preset,
      bands,
      minDecibels: minDecibels,
      maxDecibels: maxDecibels,
    );
    var matches = true;
    for (var i = 0; i < curve.length; i++) {
      if ((curve[i] - gains[i]).abs() > tolerance) {
        matches = false;
        break;
      }
    }
    if (matches) return preset;
  }
  return EqualizerPreset.custom;
}

/// Owns the device equalizer and the curve the listener dialled in.
///
/// `just_audio` only exposes the equalizer once the audio platform is active,
/// which happens on the first load. So [bands] stays empty until then and the
/// sheet says so rather than showing a spinner that may never resolve.
class EqualizerService extends ChangeNotifier {
  EqualizerService({required AppSettings settings, AndroidEqualizer? equalizer})
    : _settings = settings,
      _equalizer = equalizer;

  final AppSettings _settings;
  AndroidEqualizer? _equalizer;

  List<AndroidEqualizerBand> _handles = const <AndroidEqualizerBand>[];
  List<EqualizerBand> _bands = const <EqualizerBand>[];
  List<double> _gains = const <double>[];
  double _minDecibels = -15;
  double _maxDecibels = 15;
  String? _error;
  bool _started = false;
  bool _disposed = false;
  Timer? _saveTimer;

  /// False on every platform without a system equalizer, and in tests that do
  /// not inject one.
  bool get isSupported => _equalizer != null && _error == null;

  /// The native effect, while the device still supports it.
  AndroidEqualizer? get effect => _equalizer;

  /// The device's bands, empty until playback has activated the platform.
  List<EqualizerBand> get bands => _bands;

  /// True once the band layout is known and the sliders can be drawn.
  bool get isReady => _bands.isNotEmpty;

  /// Current gain per band, in decibels, in [bands] order.
  List<double> get gains => _gains;

  double get minDecibels => _minDecibels;
  double get maxDecibels => _maxDecibels;

  /// Whether the effect is currently bypassing the audio.
  bool get enabled => _settings.equalizerEnabled;

  /// Set when the platform refused to hand over its parameters.
  String? get error => _error;

  /// The preset the current curve corresponds to.
  EqualizerPreset get preset => presetOf(
    _gains,
    _bands,
    minDecibels: _minDecibels,
    maxDecibels: _maxDecibels,
  );

  /// Drops the effect from the pipeline and stops offering it in the UI.
  ///
  /// The effect list is fixed at player construction, so a failed load is
  /// handled by rebuilding the player without it. Playback works either way;
  /// this only removes the optional EQ on devices where it cannot start.
  void markUnsupported(Object error) {
    if (_equalizer == null) return;
    _equalizer = null;
    _error = '$error';
    _handles = const <AndroidEqualizerBand>[];
    _bands = const <EqualizerBand>[];
    _gains = const <double>[];
    _notify();
  }

  /// Waits for the device parameters, then restores the saved curve.
  ///
  /// Called once at startup. The await only completes after the first track
  /// loads, so nothing here blocks the first frame.
  Future<void> start() async {
    final effect = _equalizer;
    if (effect == null || _started) return;
    _started = true;
    try {
      final parameters = await effect.parameters;
      _minDecibels = parameters.minDecibels;
      _maxDecibels = parameters.maxDecibels;
      _handles = List<AndroidEqualizerBand>.unmodifiable(parameters.bands);
      _bands = List<EqualizerBand>.unmodifiable(<EqualizerBand>[
        for (final band in parameters.bands)
          EqualizerBand(
            index: band.index,
            centerFrequency: band.centerFrequency,
          ),
      ]);
      _gains = _fitSaved(_settings.equalizerGains);
      for (var i = 0; i < _handles.length; i++) {
        await _handles[i].setGain(_gains[i]);
      }
      await effect.setEnabled(_settings.equalizerEnabled);
    } catch (e) {
      _error = '$e';
      _started = false;
    }
    _notify();
  }

  /// Pads or trims a stored curve to the device's band count.
  ///
  /// The stored list outlives a change of phone, and a shorter list is the
  /// normal first-run case, so missing bands start flat instead of failing.
  List<double> _fitSaved(List<double> saved) {
    return List<double>.unmodifiable(<double>[
      for (var i = 0; i < _bands.length; i++)
        _roundGain(
          (i < saved.length ? saved[i] : 0.0).clamp(_minDecibels, _maxDecibels),
        ),
    ]);
  }

  /// Moves one band, writing to the device as the finger moves and persisting
  /// once the drag settles.
  Future<void> setGain(int index, double decibels) async {
    if (index < 0 || index >= _gains.length) return;
    final next = _roundGain(
      decibels.clamp(_minDecibels, _maxDecibels).toDouble(),
    );
    if ((_gains[index] - next).abs() < 0.05) return;
    _gains = List<double>.unmodifiable(
      List<double>.from(_gains)..[index] = next,
    );
    _notify();
    await _handles[index].setGain(next);
    _scheduleSave();
  }

  /// Applies a named curve. A preset is a deliberate choice, so it also turns
  /// the equalizer on — otherwise tapping "Bass" would appear to do nothing.
  Future<void> applyPreset(EqualizerPreset next) async {
    if (next == EqualizerPreset.custom || _bands.isEmpty) return;
    final curve = presetCurve(
      next,
      _bands,
      minDecibels: _minDecibels,
      maxDecibels: _maxDecibels,
    );
    _gains = List<double>.unmodifiable(curve);
    _notify();
    for (var i = 0; i < _handles.length; i++) {
      await _handles[i].setGain(curve[i]);
    }
    _saveTimer?.cancel();
    await _settings.setEqualizerGains(_gains);
    await setEnabled(true);
  }

  /// Resets every band to 0 dB without touching [enabled].
  Future<void> reset() async {
    if (_bands.isEmpty) return;
    final curve = List<double>.filled(_bands.length, 0);
    _gains = List<double>.unmodifiable(curve);
    _notify();
    for (var i = 0; i < _handles.length; i++) {
      await _handles[i].setGain(0);
    }
    _saveTimer?.cancel();
    await _settings.setEqualizerGains(_gains);
  }

  Future<void> setEnabled(bool value) async {
    if (_settings.equalizerEnabled != value) {
      await _settings.setEqualizerEnabled(value);
    }
    await _equalizer?.setEnabled(value);
    _notify();
  }

  /// Coalesces the writes of a drag into one preference write.
  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(
      const Duration(milliseconds: 400),
      () => _settings.setEqualizerGains(_gains),
    );
  }

  /// Every notification here can land after the app has torn this down — the
  /// platform answers asynchronously — so dispose sets a flag rather than
  /// letting a late `notifyListeners` throw.
  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _saveTimer?.cancel();
    super.dispose();
  }
}
