import 'package:aria/services/app_settings.dart';
import 'package:aria/services/equalizer_service.dart';
import 'package:aria/ui/widgets/equalizer_sheet.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The five bands a typical Android device reports.
const _fiveBands = <EqualizerBand>[
  EqualizerBand(index: 0, centerFrequency: 60),
  EqualizerBand(index: 1, centerFrequency: 230),
  EqualizerBand(index: 2, centerFrequency: 910),
  EqualizerBand(index: 3, centerFrequency: 3600),
  EqualizerBand(index: 4, centerFrequency: 14000),
];

Future<AppSettings> _settings([Map<String, Object> initial = const {}]) async {
  SharedPreferences.setMockInitialValues(initial);
  final settings = AppSettings();
  await settings.load();
  return settings;
}

Widget _harness(EqualizerService eq) {
  return ChangeNotifierProvider<EqualizerService>.value(
    value: eq,
    child: CupertinoApp(
      home: Builder(
        builder: (context) => CupertinoPageScaffold(
          child: Center(
            child: CupertinoButton(
              onPressed: () => showEqualizerOptions(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('band labels', () {
    test('a band below a kilohertz is the plain number', () {
      expect(equalizerBandLabel(60), '60');
      expect(equalizerBandLabel(230), '230');
      expect(equalizerBandLabel(910.4), '910');
    });

    test('a band at or above a kilohertz keeps one decimal below ten k', () {
      expect(equalizerBandLabel(1000), '1k');
      expect(equalizerBandLabel(3600), '3.6k');
      expect(equalizerBandLabel(14000), '14k');
    });

    test('a gain carries its sign and drops a trailing zero', () {
      expect(equalizerGainLabel(0), '0');
      expect(equalizerGainLabel(9), '+9');
      expect(equalizerGainLabel(-3.5), '−3.5');
      expect(equalizerGainLabel(-3), '−3');
      expect(equalizerGainLabel(8.04), '+8');
    });
  });

  group('presets', () {
    test('flat leaves every band at zero, whatever the band count', () {
      for (final bands in <List<EqualizerBand>>[
        _fiveBands,
        _fiveBands.take(4).toList(),
        _fiveBands.reversed.toList(),
      ]) {
        final curve = presetCurve(EqualizerPreset.flat, bands);
        expect(curve, hasLength(bands.length));
        expect(curve.every((g) => g == 0), isTrue);
      }
    });

    test('bass lifts the low bands and cuts the high ones', () {
      final curve = presetCurve(EqualizerPreset.bass, _fiveBands);

      expect(curve.first, greaterThan(5));
      expect(curve.last, lessThan(-5));
      // Monotonic: each band is lower than the one below it.
      for (var i = 1; i < curve.length; i++) {
        expect(curve[i], lessThan(curve[i - 1]));
      }
    });

    test('treble is the mirror of bass', () {
      final bass = presetCurve(EqualizerPreset.bass, _fiveBands);
      final treble = presetCurve(EqualizerPreset.treble, _fiveBands);

      for (var i = 0; i < bass.length; i++) {
        expect(treble[i], closeTo(-bass[i], 0.11));
      }
    });

    test('vocal peaks around the middle and pulls the sub-bass back', () {
      final curve = presetCurve(EqualizerPreset.vocal, _fiveBands);

      final peak = curve.reduce((a, b) => a > b ? a : b);
      expect(curve[2], peak);
      expect(curve[2], greaterThan(4));
      expect(curve.first, lessThan(0));
    });

    test('a curve is clamped to what the device accepts', () {
      final curve = presetCurve(
        EqualizerPreset.bass,
        _fiveBands,
        minDecibels: -3,
        maxDecibels: 3,
      );

      expect(curve.every((g) => g >= -3 && g <= 3), isTrue);
      expect(curve.first, 3);
    });

    test('a preset is recognised back from its own curve', () {
      for (final preset in const <EqualizerPreset>[
        EqualizerPreset.flat,
        EqualizerPreset.bass,
        EqualizerPreset.vocal,
        EqualizerPreset.treble,
      ]) {
        final curve = presetCurve(preset, _fiveBands);
        expect(presetOf(curve, _fiveBands), preset, reason: '$preset');
      }
    });

    test('a curve stored and reloaded still reads as its preset', () async {
      final settings = await _settings();
      final curve = presetCurve(EqualizerPreset.bass, _fiveBands);
      await settings.setEqualizerGains(curve);

      // Written as text and parsed back, so any lost precision would show up
      // here as a curve that no longer matches.
      final reloaded = AppSettings();
      await reloaded.load();

      expect(reloaded.equalizerGains, curve);
      expect(
        presetOf(reloaded.equalizerGains, _fiveBands),
        EqualizerPreset.bass,
      );
    });

    test('a hand-drawn curve reads as custom', () {
      expect(
        presetOf(<double>[0, 0, 12, 0, 0], _fiveBands),
        EqualizerPreset.custom,
      );
    });

    test('a curve saved on a device with more bands is not guessed', () {
      expect(
        presetOf(<double>[0, 0, 0], _fiveBands),
        isNot(EqualizerPreset.bass),
      );
    });
  });

  group('EqualizerService without an effect', () {
    test(
      'an effect that never resolves is dropped instead of hanging',
      () async {
        final settings = await _settings();
        final effect = AndroidEqualizer();
        final eq = EqualizerService(settings: settings, equalizer: effect);
        addTearDown(eq.dispose);

        // No platform will ever answer `parameters`, which mimics the device
        // that refuses to create the native effect.
        await eq.start();

        expect(eq.isSupported, isFalse);
        expect(eq.isReady, isFalse);
        expect(eq.error, isNotNull);
      },
    );

    test('reports unsupported and starts without throwing', () async {
      final settings = await _settings();
      final eq = EqualizerService(settings: settings);
      addTearDown(eq.dispose);

      expect(eq.isSupported, isFalse);
      expect(eq.isReady, isFalse);
      expect(eq.bands, isEmpty);

      await eq.start();
      expect(eq.error, isNull);
      expect(eq.isReady, isFalse);
    });

    test('a preset tap is a no-op instead of a crash', () async {
      final settings = await _settings();
      final eq = EqualizerService(settings: settings);
      addTearDown(eq.dispose);

      await eq.applyPreset(EqualizerPreset.bass);
      await eq.setGain(0, 5);
      await eq.reset();
      await eq.setEnabled(true);

      expect(eq.gains, isEmpty);
      expect(settings.equalizerEnabled, isTrue);
    });
  });

  group('equalizer preferences', () {
    test('default to off with a flat curve', () async {
      final settings = await _settings();

      expect(settings.equalizerEnabled, isFalse);
      expect(settings.equalizerGains, isEmpty);
    });

    test('a curve survives a relaunch', () async {
      final first = await _settings();
      await first.setEqualizerEnabled(true);
      await first.setEqualizerGains(<double>[3, 0, -2.5]);

      final second = AppSettings();
      await second.load();

      expect(second.equalizerEnabled, isTrue);
      expect(second.equalizerGains, <double>[3, 0, -2.5]);
    });

    test('a corrupt stored curve falls back to flat', () async {
      final settings = await _settings({'aria.equalizerGains': '3,oops,-2'});

      expect(settings.equalizerGains, isEmpty);
    });

    test('a curve with the same values is not written twice', () async {
      final settings = await _settings();
      await settings.setEqualizerGains(<double>[1, 1]);
      var notifications = 0;
      settings.addListener(() => notifications++);

      await settings.setEqualizerGains(<double>[1, 1]);
      expect(notifications, 0);

      await settings.setEqualizerGains(<double>[1, 2]);
      expect(notifications, 1);
    });
  });

  group('the sheet', () {
    testWidgets('says the device has no equalizer when there is none', (
      tester,
    ) async {
      final settings = await _settings();
      final eq = EqualizerService(settings: settings);
      addTearDown(eq.dispose);

      await tester.pumpWidget(_harness(eq));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Equalizer'), findsOneWidget);
      expect(find.textContaining('equalizer is unavailable'), findsOneWidget);
      expect(find.text('Flat'), findsNothing);
    });

    testWidgets('asks for a song before the bands exist', (tester) async {
      final settings = await _settings();
      // A real effect, so the service counts as supported, but nothing has
      // loaded yet so the platform has not published any bands.
      final eq = EqualizerService(
        settings: settings,
        equalizer: AndroidEqualizer(),
      );
      addTearDown(eq.dispose);

      await tester.pumpWidget(_harness(eq));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(eq.isSupported, isTrue);
      expect(eq.isReady, isFalse);
      expect(find.textContaining('Play a song'), findsOneWidget);
      expect(find.text('Preset'.toUpperCase()), findsNothing);
    });

    testWidgets('the settings row summarises the state', (tester) async {
      final unsupported = EqualizerService(settings: await _settings());
      addTearDown(unsupported.dispose);
      expect(equalizerDetail(unsupported), 'Unavailable');

      final off = EqualizerService(
        settings: await _settings(),
        equalizer: AndroidEqualizer(),
      );
      addTearDown(off.dispose);
      expect(equalizerDetail(off), 'Off');
      expect(equalizerDetail(null), 'Unavailable');
    });
  });
}
