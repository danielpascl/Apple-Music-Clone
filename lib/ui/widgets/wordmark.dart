import 'package:flutter/cupertino.dart';

/// The Aria wordmark. Picks the asset that matches the active brightness so
/// the mark keeps contrast on both light and dark backgrounds.
class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.height = 22});

  final double height;

  static const _aspect = 983 / 188;

  @override
  Widget build(BuildContext context) {
    final isDark = CupertinoTheme.brightnessOf(context) == Brightness.dark;
    return Semantics(
      label: 'Aria',
      image: true,
      child: Image.asset(
        isDark ? 'assets/logo_dark.png' : 'assets/logo_light.png',
        height: height,
        width: height * _aspect,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
        excludeFromSemantics: true,
      ),
    );
  }
}
