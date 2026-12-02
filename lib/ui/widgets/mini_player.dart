import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:provider/provider.dart';

import '../../services/player_controller.dart';
import '../apple_theme.dart';
import '../widgets/artwork.dart';

/// Persistent bar above the tab bar showing what is playing.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key, required this.onOpen, this.bottomInset = 0});

  final VoidCallback onOpen;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    return Consumer<PlayerController>(
      builder: (context, player, _) {
        final song = player.current;
        if (song == null) return SizedBox(height: bottomInset);

        final dark = context.isDark;
        final progress = player.progress;

        return Padding(
          padding: EdgeInsets.only(
            left: 14,
            right: 14,
            bottom: bottomInset + 8,
          ),
          child: GestureDetector(
            onTap: onOpen,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: Container(
                  decoration: BoxDecoration(
                    color:
                        (dark
                                ? const Color(0xFF202024)
                                : const Color(0xFFFAFAFC))
                            .withValues(alpha: 0.64),
                    border: Border.all(
                      color: AppleColors.labelOf(
                        context,
                      ).withValues(alpha: dark ? 0.14 : 0.18),
                    ),
                    borderRadius: BorderRadius.circular(13),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF000000).withValues(alpha: 0.16),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 7, 6, 7),
                        child: Row(
                          children: [
                            AlbumArt(
                              imageUrl: song.imageUrl,
                              size: 38,
                              radius: 5,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    song.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppleText.footnote(context).copyWith(
                                      color: AppleColors.labelOf(context),
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  Text(
                                    song.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppleText.caption2(context),
                                  ),
                                ],
                              ),
                            ),
                            _BarButton(
                              icon: player.isLoading
                                  ? null
                                  : (player.isPlaying
                                        ? CupertinoIcons.pause_fill
                                        : CupertinoIcons.play_fill),
                              busy: player.isLoading,
                              onTap: player.toggle,
                              size: 26,
                            ),
                            _BarButton(
                              icon: CupertinoIcons.forward_fill,
                              onTap: player.next,
                              size: 24,
                            ),
                            const SizedBox(width: 2),
                          ],
                        ),
                      ),
                      SizedBox(
                        height: 2.5,
                        child: Stack(
                          children: [
                            Container(color: AppleColors.fillOf(context)),
                            FractionallySizedBox(
                              widthFactor: progress,
                              child: Container(
                                color: AppleColors.brandOf(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({
    required this.icon,
    required this.onTap,
    this.size = 22,
    this.busy = false,
  });

  final IconData? icon;
  final VoidCallback onTap;
  final double size;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size(40, 40),
      pressedOpacity: 0.4,
      onPressed: onTap,
      child: busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CupertinoActivityIndicator(radius: 8),
            )
          : Icon(icon, size: size, color: AppleColors.labelOf(context)),
    );
  }
}
