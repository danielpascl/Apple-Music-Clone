import 'package:flutter/cupertino.dart';

import '../apple_theme.dart';

/// The gradient used for station artwork, shared by the Radio grid and the
/// station cards on Home so the two surfaces look like one product.
BoxDecoration stationGradient(BuildContext context, {double radius = 11}) {
  final accent = AppleColors.brandOf(context);
  return BoxDecoration(
    borderRadius: BorderRadius.circular(radius),
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [accent.withValues(alpha: 0.85), accent.withValues(alpha: 0.35)],
    ),
  );
}

/// Square cover for a station that has no artwork of its own.
class StationCover extends StatelessWidget {
  const StationCover({super.key, required this.size, this.radius = 9});

  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: stationGradient(context, radius: radius),
      alignment: Alignment.center,
      child: Icon(
        CupertinoIcons.dot_radiowaves_left_right,
        size: size * 0.26,
        color: const Color(0xFFFFFFFF).withValues(alpha: 0.92),
      ),
    );
  }
}
