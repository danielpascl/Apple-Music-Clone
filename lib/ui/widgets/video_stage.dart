import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../models/song.dart';
import '../../models/subtitle.dart';
import '../../services/app_settings.dart';
import '../../services/player_controller.dart';
import '../../services/yt_music_api.dart';
import '../apple_theme.dart';
import 'artwork.dart';

/// The artwork slot on the player, upgraded to a moving picture when the
/// listener asks for one.
///
/// Audio is never routed through this widget: the music keeps coming from the
/// real player so gapless queues, crossfade and the lock screen all behave
/// exactly as they do with the screen off. The video element is muted and only
/// chases the audio's position, which is what lets a track that has no video
/// fall back to its cover art without interrupting playback.
class VideoStage extends StatefulWidget {
  const VideoStage({
    super.key,
    required this.song,
    required this.player,
    required this.size,
  });

  final Song song;
  final PlayerController player;

  /// Height of the slot. The video keeps its own 16:9 shape inside it so the
  /// rows below never move when the picture appears.
  final double size;

  @override
  State<VideoStage> createState() => _VideoStageState();
}

class _VideoStageState extends State<VideoStage> {
  VideoPlayerController? _controller;
  SubtitleTrack? _subtitles;

  /// True once the track is known to have no usable video; the stage then
  /// renders the plain artwork and stops trying.
  bool _noVideo = false;

  int _loadToken = 0;
  bool _listening = false;
  Timer? _syncTimer;

  @override
  void initState() {
    super.initState();
    widget.player.addListener(_onPlayerChanged);
    _listening = true;
    _open();
  }

  @override
  void didUpdateWidget(covariant VideoStage old) {
    super.didUpdateWidget(old);
    if (old.player != widget.player) {
      old.player.removeListener(_onPlayerChanged);
      widget.player.addListener(_onPlayerChanged);
    }
    if (old.song.id != widget.song.id) _open();
  }

  @override
  void dispose() {
    _loadToken++;
    if (_listening) widget.player.removeListener(_onPlayerChanged);
    _syncTimer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Loading
  // ---------------------------------------------------------------------------

  Future<void> _open() async {
    final token = ++_loadToken;
    await _teardown();
    if (!mounted) return;
    setState(() {
      _noVideo = false;
      _subtitles = null;
    });

    final api = context.read<YtMusicApi>();
    final settings = context.read<AppSettings>();
    final song = widget.song;

    String? url;
    try {
      url = await api.videoUrl(song);
    } catch (_) {
      url = null;
    }
    if (token != _loadToken || !mounted) return;
    if (url == null) {
      setState(() => _noVideo = true);
      return;
    }

    final controller = VideoPlayerController.networkUrl(
      Uri.parse(url),
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    try {
      await controller.initialize();
      await controller.setVolume(0);
      await controller.setLooping(false);
      await controller.seekTo(widget.player.position);
      if (widget.player.isPlaying) await controller.play();
    } catch (_) {
      await controller.dispose();
      if (!mounted || token != _loadToken) return;
      setState(() => _noVideo = true);
      return;
    }

    if (!mounted || token != _loadToken) {
      await controller.dispose();
      return;
    }
    setState(() => _controller = controller);
    _startSyncTimer();

    if (!settings.subtitlesEnabled) return;
    String? vtt;
    try {
      vtt = await api.captionVtt(song, language: settings.language);
    } catch (_) {
      vtt = null;
    }
    if (!mounted || token != _loadToken || vtt == null) return;
    final track = SubtitleTrack.parse(vtt, label: settings.language);
    if (track.isEmpty) return;
    setState(() => _subtitles = track);
  }

  Future<void> _teardown() async {
    _syncTimer?.cancel();
    _syncTimer = null;
    final controller = _controller;
    _controller = null;
    if (controller != null) await controller.dispose();
  }

  // ---------------------------------------------------------------------------
  // Keeping the picture with the sound
  // ---------------------------------------------------------------------------

  /// A 240 ms tick would be plenty on its own, but the video needs to survive
  /// the audio stalling (buffering, a seek, a pause the user did not cause), so
  /// a light timer also pushes it back in step.
  void _startSyncTimer() {
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      _sync(force: true);
    });
  }

  void _onPlayerChanged() {
    _sync();
    if (mounted) setState(() {});
  }

  /// Nudges the video after the audio.
  ///
  /// [force] also reconciles play/pause, which the tick alone would otherwise
  /// only notice on the next state change.
  void _sync({bool force = false}) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    final target = widget.player.position;
    final drift = target - controller.value.position;
    if (drift.abs() > const Duration(milliseconds: 400)) {
      controller.seekTo(target);
    }

    final playing = widget.player.isPlaying;
    if (force || controller.value.isPlaying != playing) {
      if (playing && !controller.value.isPlaying) {
        controller.play();
      } else if (!playing && controller.value.isPlaying) {
        controller.pause();
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final fallback = AlbumArt(
      imageUrl: widget.song.imageUrl,
      size: widget.size,
      radius: 12,
      shadow: true,
    );

    final controller = _controller;
    if (_noVideo || controller == null) return fallback;

    final width = widget.size;
    final height = width * 9 / 16;
    final cue = _subtitles?.cueAt(widget.player.position);

    return SizedBox(
      width: width,
      height: widget.size,
      child: Center(
        child: Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: const Color(0xFF000000),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF000000).withValues(alpha: 0.22),
                blurRadius: 18,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _Surface(controller: controller),
                if (cue != null)
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: _SubtitleLine(text: cue.text),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Surface extends StatelessWidget {
  const _Surface({required this.controller});

  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context) {
    final size = controller.value.size;
    return Center(
      child: AspectRatio(
        aspectRatio: size.width > 0 && size.height > 0
            ? size.width / size.height
            : 16 / 9,
        child: VideoPlayer(controller),
      ),
    );
  }
}

/// One line of dialogue, styled the way a system player draws it: no box, a
/// heavy shadow instead, so it stays legible over any frame without covering
/// the picture.
class _SubtitleLine extends StatelessWidget {
  const _SubtitleLine({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 18, 14, 12),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0x99000000), Color(0x00000000)],
        ),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: AppleText.footnote(context).copyWith(
          color: const Color(0xFFFFFFFF),
          fontWeight: FontWeight.w500,
          height: 1.28,
          shadows: const [
            Shadow(
              color: Color(0xCC000000),
              blurRadius: 8,
              offset: Offset(0, 1),
            ),
          ],
        ),
      ),
    );
  }
}
