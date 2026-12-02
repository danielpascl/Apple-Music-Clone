import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:palette_generator/palette_generator.dart';

import 'artwork_source.dart';

/// Apple Music–style colour tokens. Every token resolves against the ambient
/// [Brightness] so the same widget code works in light and dark mode.
class AppleColors {
  const AppleColors._();

  /// Apple Music brand pink/red.
  static const brand = ColourPair(
    light: Color(0xFFFF0140),
    dark: Color(0xFFF75C89),
  );

  /// iOS system blue used for links and inline controls.
  static const link = ColourPair(
    light: Color(0xFF0088FF),
    dark: Color(0xFF0087FE),
  );

  static const background = ColourPair(
    light: Color(0xFFFFFFFF),
    dark: Color(0xFF000000),
  );
  static const elevated = ColourPair(
    light: Color(0xFFFFFFFF),
    dark: Color(0xFF1C1C1E),
  );
  static const grouped = ColourPair(
    light: Color(0xFFF2F2F7),
    dark: Color(0xFF1C1C1E),
  );
  static const groupedElevated = ColourPair(
    light: Color(0xFFFFFFFF),
    dark: Color(0xFF2C2C2E),
  );

  static const label = ColourPair(
    light: Color(0xFF000000),
    dark: Color(0xFFFFFFFF),
  );
  static const secondaryLabel = ColourPair(
    light: Color(0x993C3C43),
    dark: Color(0x99EBEBF5),
  );
  static const tertiaryLabel = ColourPair(
    light: Color(0x4D3C3C43),
    dark: Color(0x4DEBEBF5),
  );
  static const quaternaryLabel = ColourPair(
    light: Color(0x2E3C3C43),
    dark: Color(0x33EBEBF5),
  );

  static const separator = ColourPair(
    light: Color(0xFFC6C6C8),
    dark: Color(0xFF38383A),
  );
  static const fill = ColourPair(
    light: Color(0x1F767680),
    dark: Color(0x33767680),
  );
  static const icon = ColourPair(
    light: Color(0xFF8E8E93),
    dark: Color(0xFF98989D),
  );

  static const green = ColourPair(
    light: Color(0xFF34C759),
    dark: Color(0xFF30D158),
  );
  static const orange = ColourPair(
    light: Color(0xFFFF9500),
    dark: Color(0xFFFF9F0A),
  );

  // Resolvers -------------------------------------------------------------
  static Color brandOf(BuildContext c) => brand.resolve(c);
  static Color linkOf(BuildContext c) => link.resolve(c);
  static Color backgroundOf(BuildContext c) => background.resolve(c);
  static Color elevatedOf(BuildContext c) => elevated.resolve(c);
  static Color groupedOf(BuildContext c) => grouped.resolve(c);
  static Color groupedElevatedOf(BuildContext c) => groupedElevated.resolve(c);
  static Color labelOf(BuildContext c) => label.resolve(c);
  static Color secondaryLabelOf(BuildContext c) => secondaryLabel.resolve(c);
  static Color tertiaryLabelOf(BuildContext c) => tertiaryLabel.resolve(c);
  static Color quaternaryLabelOf(BuildContext c) => quaternaryLabel.resolve(c);
  static Color separatorOf(BuildContext c) => separator.resolve(c);
  static Color fillOf(BuildContext c) => fill.resolve(c);
  static Color iconOf(BuildContext c) => icon.resolve(c);
}

/// Light/dark colour pair that resolves against the ambient brightness.
class ColourPair {
  const ColourPair({required this.light, required this.dark});

  final Color light;
  final Color dark;

  Color resolve(BuildContext context) =>
      CupertinoDynamicColor.resolve(raw, context);

  CupertinoDynamicColor get raw =>
      CupertinoDynamicColor.withBrightness(color: light, darkColor: dark);
}

/// Typography scale derived from the Figma frames (SF Pro metrics).
class AppleText {
  const AppleText._();

  static TextStyle largeTitle(BuildContext c) =>
      _t(c, 34, FontWeight.w700, 0.37);
  static TextStyle title(BuildContext c) => _t(c, 28, FontWeight.w700, 0.36);
  static TextStyle title2(BuildContext c) => _t(c, 22, FontWeight.w700, 0.35);
  static TextStyle title3(BuildContext c) => _t(c, 20, FontWeight.w600, 0.38);
  static TextStyle headline(BuildContext c) => _t(c, 17, FontWeight.w600, -0.4);
  static TextStyle body(BuildContext c) => _t(c, 17, FontWeight.w400, -0.4);
  static TextStyle callout(BuildContext c) => _t(c, 16, FontWeight.w400, -0.32);
  static TextStyle subhead(BuildContext c) =>
      _t(c, 15, FontWeight.w400, -0.24, AppleColors.secondaryLabelOf(c));
  static TextStyle footnote(BuildContext c) =>
      _t(c, 13, FontWeight.w400, -0.08, AppleColors.secondaryLabelOf(c));
  static TextStyle caption(BuildContext c) =>
      _t(c, 12, FontWeight.w400, 0, AppleColors.secondaryLabelOf(c));
  static TextStyle caption2(BuildContext c) =>
      _t(c, 11, FontWeight.w400, 0.07, AppleColors.secondaryLabelOf(c));

  static TextStyle _t(
    BuildContext c,
    double size,
    FontWeight weight,
    double spacing, [
    Color? color,
  ]) => TextStyle(
    fontFamily: AriaTheme.fontFamily,
    fontSize: size,
    fontWeight: weight,
    letterSpacing: spacing,
    height: 1.2,
    color: color ?? AppleColors.labelOf(c),
  );
}

/// Ready-made [CupertinoThemeData] for both appearances.
class AriaTheme {
  const AriaTheme._();

  static const fontFamily = 'Helvetica';

  static CupertinoThemeData light() => _build(Brightness.light);
  static CupertinoThemeData dark() => _build(Brightness.dark);

  static CupertinoThemeData _build(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final bg = isDark
        ? AppleColors.background.dark
        : AppleColors.background.light;
    final fg = isDark ? AppleColors.label.dark : AppleColors.label.light;
    final brandColor = isDark
        ? AppleColors.brand.dark
        : AppleColors.brand.light;

    return CupertinoThemeData(
      brightness: brightness,
      primaryColor: brandColor,
      primaryContrastingColor: const Color(0xFFFFFFFF),
      scaffoldBackgroundColor: bg,
      barBackgroundColor: bg,
      textTheme: CupertinoTextThemeData(
        textStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 17,
          letterSpacing: -0.4,
          color: fg,
        ),
        navLargeTitleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 34,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.37,
          color: fg,
        ),
        navTitleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 17,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.4,
          color: fg,
        ),
        navActionTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 17,
          letterSpacing: -0.4,
          color: brandColor,
        ),
      ),
    );
  }
}

/// Extracts a dominant, readable accent colour from album artwork.
class ArtworkPalette {
  const ArtworkPalette._();

  static Future<Color> of(ImageProvider provider, Brightness brightness) async {
    final fallback = brightness == Brightness.dark
        ? AppleColors.grouped.dark
        : AppleColors.grouped.light;
    try {
      final image = await _load(provider);
      if (image == null) return fallback;
      final generator = await PaletteGenerator.fromImage(
        image,
        maximumColorCount: 24,
      );
      image.dispose();
      final target = brightness == Brightness.dark ? 0.55 : 0.42;
      final candidates = [
        generator.darkVibrantColor,
        generator.vibrantColor,
        generator.darkMutedColor,
        generator.mutedColor,
        generator.dominantColor,
      ].whereType<PaletteColor>();

      PaletteColor? best;
      var bestDelta = double.infinity;
      for (final c in candidates) {
        final delta = (HSLColor.fromColor(c.color).lightness - target).abs();
        if (delta < bestDelta) {
          bestDelta = delta;
          best = c;
        }
      }
      if (best == null) return fallback;
      final hsl = HSLColor.fromColor(best.color);
      return hsl
          .withSaturation(hsl.saturation.clamp(0.15, 0.85))
          .withLightness(hsl.lightness.clamp(0.18, 0.72))
          .toColor();
    } catch (_) {
      return fallback;
    }
  }

  /// Loads [provider] into a [ui.Image] for analysis.
  ///
  /// `PaletteGenerator.fromImageProvider` resolves the stream without an error
  /// listener, so a failed request (offline, dead artwork URL) throws out of the
  /// caller instead of falling back. Owning the stream lets a broken thumbnail
  /// degrade to [fallback] like any other palette failure.
  static Future<ui.Image?> _load(ImageProvider provider) {
    final completer = Completer<ui.Image?>();
    final stream = provider.resolve(
      ImageConfiguration.empty.copyWith(size: const Size(88, 88)),
    );
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        stream.removeListener(listener);
        if (!completer.isCompleted) completer.complete(info.image);
      },
      onError: (_, __) {
        stream.removeListener(listener);
        if (!completer.isCompleted) completer.complete(null);
      },
    );
    stream.addListener(listener);
    return completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        stream.removeListener(listener);
        return null;
      },
    );
  }

  static Future<Color> fromUrl(String url, Brightness brightness) =>
      of(artworkImageProvider(url) ?? const NetworkImage(''), brightness);
}

/// Small helpers used across screens.
extension AriaContext on BuildContext {
  Brightness get brightness => CupertinoTheme.brightnessOf(this);
  bool get isDark => brightness == Brightness.dark;
  Color get brandColor => AppleColors.brandOf(this);
  Color get backgroundColor => AppleColors.backgroundOf(this);

  /// Height the floating mini player + tab bar occupy at the bottom of the
  /// screen, including the home-indicator inset.
  ///
  /// Scrollables run edge to edge underneath the overlay, so every scroll view
  /// has to end with a spacer of this height or its last row is hidden behind
  /// the pill bar.
  double get overlayInset =>
      AriaLayout.overlayHeight + MediaQuery.paddingOf(this).bottom;
}

/// Layout constants shared by the shell and the scroll views underneath it.
class AriaLayout {
  const AriaLayout._();

  /// Mini player (≈54) + its 8px gap + the 62px tab capsule + 8px of padding.
  static const overlayHeight = 132.0;
}

/// A blurred, tinted artwork backdrop used behind Now Playing and detail
/// headers.
class ArtworkBackdrop extends StatelessWidget {
  const ArtworkBackdrop({
    super.key,
    required this.imageUrl,
    this.blurSigma = 42,
    this.opacity = 0.9,
    this.tint,
    this.tintAlpha = 0.28,
    this.fadeToBackground = false,
    this.decodeWidth = 480,
    this.child,
  });

  final String imageUrl;
  final double blurSigma;

  /// How strongly the page background veils the artwork.
  final double opacity;

  /// Optional colour wash painted over the artwork, fading out downwards.
  final Color? tint;
  final double tintAlpha;

  /// Dissolves the artwork into the page instead of ending on a hard edge,
  /// which is what detail headers need.
  final bool fadeToBackground;

  /// Artwork is blurred anyway, so it is decoded at [decodeWidth] pixels wide
  /// instead of full resolution — sharper results *and* far less memory.
  final int decodeWidth;

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final bg = AppleColors.backgroundOf(context);
    final veil = fadeToBackground
        ? BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                bg.withValues(alpha: opacity),
                bg.withValues(alpha: (opacity + 1) / 2),
                bg,
              ],
              stops: const [0, 0.62, 1],
            ),
          )
        : BoxDecoration(color: bg.withValues(alpha: opacity));

    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: AppleColors.groupedOf(context)),
        if (imageUrl.isNotEmpty)
          // An ImageFiltered blur paints well outside its own bounds — with a
          // large sigma that is hundreds of pixels of artwork smeared over
          // whatever follows the backdrop. Clip it to the box it is meant to
          // fill.
          ClipRect(
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(
                sigmaX: blurSigma,
                sigmaY: blurSigma,
                tileMode: TileMode.clamp,
              ),
              child: isFileArtwork(imageUrl)
                  ? Image.file(
                      File(artworkFilePath(imageUrl)),
                      fit: BoxFit.cover,
                      cacheWidth: decodeWidth,
                      filterQuality: FilterQuality.medium,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                    )
                  : Image.network(
                      imageUrl,
                      fit: BoxFit.cover,
                      cacheWidth: decodeWidth,
                      filterQuality: FilterQuality.medium,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                    ),
            ),
          ),
        DecoratedBox(decoration: veil),
        if (tint != null)
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  tint!.withValues(alpha: tintAlpha),
                  tint!.withValues(alpha: 0),
                ],
                stops: const [0, 0.92],
              ),
            ),
          ),
        if (child != null) child!,
      ],
    );
  }
}
