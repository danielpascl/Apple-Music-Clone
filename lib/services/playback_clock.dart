import 'dart:math' as math;

/// Volume multiplier for the fade at each end of a track.
///
/// The player hands whole tracks to the platform as one gapless queue, so a
/// true overlap of two streams is not available: the closest honest reading of
/// "crossfade" is to ramp the volume down over the tail of a track and back up
/// over the head of the next one. On a gapless queue those two ramps meet with
/// no silence between them, which is what the listener actually hears.
///
/// Returns 1 whenever there is nothing to fade.
double crossfadeGain({
  required Duration position,
  required Duration? duration,
  required Duration crossfade,
}) {
  if (crossfade <= Duration.zero) return 1;
  final total = duration?.inMilliseconds ?? 0;
  if (total <= 0) return 1;

  final fade = crossfade.inMilliseconds;
  final at = position.inMilliseconds.clamp(0, total);
  final fadeIn = (at / fade).clamp(0.0, 1.0);
  final fadeOut = ((total - at) / fade).clamp(0.0, 1.0);
  return math.min(fadeIn, fadeOut);
}

/// Clock readout for the sleep timer, e.g. `14:59`.
String countdownLabel(Duration remaining) {
  final left = remaining.isNegative ? Duration.zero : remaining;
  final minutes = left.inMinutes;
  final seconds = left.inSeconds.remainder(60);
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}

/// `1x`, `0.75x` — no trailing zeros, so the row of speeds reads evenly.
String speedLabel(double speed) {
  final text = speed
      .toStringAsFixed(2)
      .replaceFirst(RegExp(r'0+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
  return '${text}x';
}

/// The lengths offered by the sleep timer, in minutes.
const sleepPresets = <int>[15, 30, 45, 60, 90];

/// The speeds offered in the options sheet.
const speedPresets = <double>[0.5, 0.75, 1, 1.25, 1.5, 2];
