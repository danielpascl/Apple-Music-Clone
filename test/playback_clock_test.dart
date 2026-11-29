import 'package:aria/services/playback_clock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('crossfadeGain', () {
    const track = Duration(minutes: 3);
    const fade = Duration(seconds: 6);

    test('is a no-op when the feature is off', () {
      expect(
        crossfadeGain(
          position: const Duration(seconds: 2),
          duration: track,
          crossfade: Duration.zero,
        ),
        1,
      );
    });

    test('is a no-op before the duration is known', () {
      expect(
        crossfadeGain(
          position: const Duration(seconds: 2),
          duration: null,
          crossfade: fade,
        ),
        1,
      );
    });

    test('ramps up over the head of the track', () {
      expect(
        crossfadeGain(
          position: Duration.zero,
          duration: track,
          crossfade: fade,
        ),
        0,
      );
      expect(
        crossfadeGain(
          position: const Duration(seconds: 3),
          duration: track,
          crossfade: fade,
        ),
        closeTo(0.5, 0.001),
      );
    });

    test('is full volume in the middle', () {
      expect(
        crossfadeGain(
          position: const Duration(seconds: 90),
          duration: track,
          crossfade: fade,
        ),
        1,
      );
    });

    test('ramps down over the tail of the track', () {
      expect(
        crossfadeGain(
          position: const Duration(seconds: 177),
          duration: track,
          crossfade: fade,
        ),
        closeTo(0.5, 0.001),
      );
      expect(
        crossfadeGain(position: track, duration: track, crossfade: fade),
        0,
      );
    });

    test(
      'takes the lower of the two ramps on a track shorter than the fade',
      () {
        // A 4s track with a 6s fade: the tail is already inside the head ramp.
        const short = Duration(seconds: 4);
        for (var ms = 0; ms <= 4000; ms += 250) {
          final gain = crossfadeGain(
            position: Duration(milliseconds: ms),
            duration: short,
            crossfade: fade,
          );
          final head = ms / 6000;
          final tail = (4000 - ms) / 6000;
          expect(gain, closeTo(head < tail ? head : tail, 0.0001));
          expect(gain, inInclusiveRange(0, 1));
        }
      },
    );

    test('clamps a position past the end', () {
      expect(
        crossfadeGain(
          position: const Duration(seconds: 999),
          duration: track,
          crossfade: fade,
        ),
        0,
      );
    });
  });

  group('countdownLabel', () {
    test('formats minutes and padded seconds', () {
      expect(countdownLabel(const Duration(minutes: 15)), '15:00');
      expect(countdownLabel(const Duration(minutes: 14, seconds: 59)), '14:59');
      expect(countdownLabel(const Duration(seconds: 5)), '0:05');
    });

    test('never shows a negative clock', () {
      expect(countdownLabel(const Duration(seconds: -30)), '0:00');
      expect(countdownLabel(Duration.zero), '0:00');
    });

    test('keeps counting past an hour in minutes', () {
      expect(countdownLabel(const Duration(minutes: 90)), '90:00');
    });
  });

  group('speedLabel', () {
    test('drops trailing zeros', () {
      expect(speedLabel(1), '1x');
      expect(speedLabel(1.5), '1.5x');
      expect(speedLabel(0.75), '0.75x');
      expect(speedLabel(1.25), '1.25x');
      expect(speedLabel(2), '2x');
    });
  });

  test('presets are ordered and contain normal speed', () {
    expect(sleepPresets, orderedEquals(<int>[15, 30, 45, 60, 90]));
    expect(speedPresets, contains(1.0));
    expect(
      speedPresets,
      orderedEquals(List<double>.from(speedPresets)..sort()),
    );
  });
}
