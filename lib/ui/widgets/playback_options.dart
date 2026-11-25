import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../services/app_settings.dart';
import '../../services/playback_clock.dart';
import '../../services/player_controller.dart';
import '../apple_theme.dart';

/// Opens the playback sheet: speed, sleep timer and crossfade in one place.
///
/// These are the three controls a listener reaches for *while* music is playing,
/// so they live on the player rather than three levels deep in Settings. The
/// values are still persisted through [AppSettings] — this sheet only edits them.
Future<void> showPlaybackOptions(BuildContext context) {
  return showCupertinoModalPopup<void>(
    context: context,
    builder: (_) => const _PlaybackOptionsSheet(),
  );
}

class _PlaybackOptionsSheet extends StatelessWidget {
  const _PlaybackOptionsSheet();

  static const _crossfadePresets = <int>[0, 3, 6, 9, 12];

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final player = context.watch<PlayerController>();
    final background = AppleColors.groupedElevatedOf(context);

    return Container(
      decoration: BoxDecoration(
        color: background,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.only(bottom: 12),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Grabber(),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 4, 22, 14),
                child: Row(
                  children: [
                    Text('Playback', style: AppleText.title3(context)),
                    const Spacer(),
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(44, 32),
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(
                        'Done',
                        style: AppleText.callout(context).copyWith(
                          color: AppleColors.brandOf(context),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              _Section(
                title: 'Speed',
                children: [
                  for (final speed in speedPresets)
                    _Choice(
                      label: speedLabel(speed),
                      selected: (settings.playbackSpeed - speed).abs() < 0.001,
                      onTap: () => settings.setPlaybackSpeed(speed),
                    ),
                ],
              ),

              _Section(
                title: 'Sleep Timer',
                footnote: _sleepFootnote(player),
                trailing: player.sleepArmed
                    ? _Choice(
                        label: 'Cancel',
                        selected: false,
                        onTap: player.cancelSleepTimer,
                      )
                    : null,
                children: [
                  for (final minutes in sleepPresets)
                    _Choice(
                      label: '$minutes min',
                      selected:
                          player.sleepArmed &&
                          !player.sleepAtTrackEnd &&
                          player.sleepRemaining != null &&
                          _matchesRemaining(player.sleepRemaining!, minutes),
                      onTap: () =>
                          player.startSleepTimer(Duration(minutes: minutes)),
                    ),
                  _Choice(
                    label: 'End of track',
                    selected: player.sleepAtTrackEnd,
                    onTap: player.sleepAfterTrack,
                  ),
                ],
              ),

              _Section(
                title: 'Video',
                footnote: _videoFootnote(settings),
                children: [
                  _Choice(
                    label: 'Off',
                    selected: !settings.videoEnabled,
                    onTap: () => settings.setVideoEnabled(false),
                  ),
                  _Choice(
                    label: 'On',
                    selected: settings.videoEnabled,
                    onTap: () => settings.setVideoEnabled(true),
                  ),
                ],
              ),

              if (settings.videoEnabled)
                _Section(
                  title: 'Subtitles',
                  footnote:
                      'Captions come from the video itself, so a track '
                      'uploaded without them shows none.',
                  children: [
                    _Choice(
                      label: 'Off',
                      selected: !settings.subtitlesEnabled,
                      onTap: () => settings.setSubtitlesEnabled(false),
                    ),
                    _Choice(
                      label: 'On',
                      selected: settings.subtitlesEnabled,
                      onTap: () => settings.setSubtitlesEnabled(true),
                    ),
                  ],
                ),

              _Section(
                title: 'Crossfade',
                footnote:
                    'Fades each track out and the next one in. '
                    'Needs a queue longer than one song.',
                children: [
                  for (final seconds in _crossfadePresets)
                    _Choice(
                      label: seconds == 0 ? 'Off' : '${seconds}s',
                      selected: settings.crossfadeSeconds == seconds,
                      onTap: () => settings.setCrossfadeSeconds(seconds),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// True when a running countdown is close enough to [minutes] that its pill
  /// should stay lit. The timer is tied to a wall clock, so the remaining time
  /// drifts below the preset by fractions of a second while it counts.
  static bool _matchesRemaining(Duration remaining, int minutes) {
    final target = Duration(minutes: minutes);
    final delta = remaining - target;
    return delta.inSeconds >= 0 && delta.inSeconds <= 1;
  }

  /// Explains what the switch costs, since the difference is real: a muxed
  /// 720p stream is roughly ten times the bitrate of the audio-only one.
  static String _videoFootnote(AppSettings settings) => settings.videoEnabled
      ? 'Plays the music video in the artwork slot. Uses much more data.'
      : 'Shows the cover art while the music plays.';

  static String? _sleepFootnote(PlayerController player) {
    if (player.sleepAtTrackEnd) return 'Stopping after this track.';
    final remaining = player.sleepRemaining;
    if (remaining == null) {
      return 'Pauses playback once the timer runs out.';
    }
    return 'Stopping in ${countdownLabel(remaining)}.';
  }
}

class _Grabber extends StatelessWidget {
  const _Grabber();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        margin: const EdgeInsets.only(top: 8, bottom: 10),
        width: 36,
        height: 5,
        decoration: BoxDecoration(
          color: AppleColors.quaternaryLabelOf(context),
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.children,
    this.footnote,
    this.trailing,
  });

  final String title;
  final List<Widget> children;
  final String? footnote;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                title.toUpperCase(),
                style: AppleText.caption2(context).copyWith(
                  color: AppleColors.secondaryLabelOf(context),
                  letterSpacing: 0.6,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              if (trailing != null) trailing!,
            ],
          ),
          const SizedBox(height: 9),
          Wrap(spacing: 8, runSpacing: 8, children: children),
          if (footnote != null) ...[
            const SizedBox(height: 9),
            Text(
              footnote!,
              style: AppleText.caption2(
                context,
              ).copyWith(color: AppleColors.tertiaryLabelOf(context)),
            ),
          ],
        ],
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final brand = AppleColors.brandOf(context);
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? brand.withValues(alpha: 0.16)
              : AppleColors.fillOf(context),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? brand.withValues(alpha: 0.55)
                : const Color(0x00000000),
          ),
        ),
        child: Text(
          label,
          style: AppleText.subhead(context).copyWith(
            color: selected ? brand : AppleColors.labelOf(context),
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}
