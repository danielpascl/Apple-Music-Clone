import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/cupertino.dart';

/// A slider whose whole track is draggable.
///
/// [CupertinoSlider] only hit-tests within a thumb's grab radius of the thumb
/// itself (`(position.dx - thumbCenter).abs() < radius + padding`), so tapping
/// or dragging anywhere else along the track does nothing and the control reads
/// as locked. This one takes every pointer on the track, jumps the thumb to the
/// finger and then tracks it one-to-one, while painting the same look.
class AriaSlider extends StatefulWidget {
  const AriaSlider({
    super.key,
    required this.value,
    this.onChanged,
    this.onChangeEnd,
    this.onChangeStart,
    this.activeColor,
    this.thumbColor,
    this.trackColor,
    this.height = 44,
    this.trackHeight = 2,
    this.thumbRadius = CupertinoThumbPainter.radius,
  });

  /// Current position, clamped to 0..1.
  final double value;

  /// Called continuously while the finger moves. A null callback disables the
  /// slider, matching [CupertinoSlider].
  final ValueChanged<double>? onChanged;

  /// Called once the finger lifts, with the final position.
  final ValueChanged<double>? onChangeEnd;

  final VoidCallback? onChangeStart;

  final Color? activeColor;
  final Color? thumbColor;
  final Color? trackColor;

  /// Height of the touch target, not of the track.
  final double height;
  final double trackHeight;
  final double thumbRadius;

  @override
  State<AriaSlider> createState() => _AriaSliderState();
}

class _AriaSliderState extends State<AriaSlider> {
  double? _last;
  double? _downFraction;

  bool get _enabled => widget.onChanged != null;

  double _fractionAt(double dx, double width, {required bool rtl}) {
    final span = width - widget.thumbRadius * 2;
    if (span <= 0) return 0;
    final x = rtl ? width - dx : dx;
    return ((x - widget.thumbRadius) / span).clamp(0.0, 1.0);
  }

  void _emit(double fraction) {
    _last = fraction;
    widget.onChanged?.call(fraction);
  }

  void _finish() {
    final value = _last;
    _last = null;
    _downFraction = null;
    if (value != null) widget.onChangeEnd?.call(value);
  }

  void _nudge(double delta) {
    final current = widget.value.isNaN ? 0.0 : widget.value;
    final next = (current + delta).clamp(0.0, 1.0);
    widget.onChangeStart?.call();
    widget.onChanged?.call(next);
    widget.onChangeEnd?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final value = widget.value.isNaN ? 0.0 : widget.value.clamp(0.0, 1.0);
    final rtl = Directionality.maybeOf(context) == TextDirection.rtl;
    final active =
        widget.activeColor ?? CupertinoTheme.of(context).primaryColor;
    final track =
        widget.trackColor ??
        CupertinoDynamicColor.resolve(CupertinoColors.systemFill, context);
    final thumb =
        widget.thumbColor ??
        CupertinoDynamicColor.resolve(CupertinoColors.white, context);

    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final enabled = _enabled;
          return Semantics(
            container: enabled,
            slider: enabled,
            onIncrease: enabled ? () => _nudge(0.05) : null,
            onDecrease: enabled ? () => _nudge(-0.05) : null,
            child: Listener(
              // Record the touch-down point: `onHorizontalDragStart` reports the
              // position after the drag slop has been consumed, which would make
              // the thumb jump ~18 px past the finger on a quick drag.
              onPointerDown: !enabled
                  ? null
                  : (event) => _downFraction = _fractionAt(
                      event.localPosition.dx,
                      width,
                      rtl: rtl,
                    ),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: !enabled
                    ? null
                    : (details) {
                        _emit(
                          _fractionAt(
                            details.localPosition.dx,
                            width,
                            rtl: rtl,
                          ),
                        );
                        _finish();
                      },
                onHorizontalDragStart: !enabled
                    ? null
                    : (details) {
                        widget.onChangeStart?.call();
                        _emit(
                          _downFraction ??
                              _fractionAt(
                                details.localPosition.dx,
                                width,
                                rtl: rtl,
                              ),
                        );
                      },
                onHorizontalDragUpdate: !enabled
                    ? null
                    : (details) => _emit(
                        _fractionAt(details.localPosition.dx, width, rtl: rtl),
                      ),
                onHorizontalDragEnd: !enabled ? null : (_) => _finish(),
                onHorizontalDragCancel: !enabled ? null : _finish,
                child: CustomPaint(
                  size: Size(width, widget.height),
                  painter: _AriaSliderPainter(
                    value: rtl ? 1 - value : value,
                    activeColor: active,
                    trackColor: track,
                    thumbColor: thumb,
                    trackHeight: widget.trackHeight,
                    thumbRadius: widget.thumbRadius,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _AriaSliderPainter extends CustomPainter {
  _AriaSliderPainter({
    required this.value,
    required this.activeColor,
    required this.trackColor,
    required this.thumbColor,
    required this.trackHeight,
    required this.thumbRadius,
  });

  final double value;
  final Color activeColor;
  final Color trackColor;
  final Color thumbColor;
  final double trackHeight;
  final double thumbRadius;

  @override
  void paint(Canvas canvas, Size size) {
    final centreY = size.height / 2;
    final left = thumbRadius;
    final right = size.width - thumbRadius;
    if (right <= left) return;

    final thumbX = lerpDouble(left, right, value)!;
    final radius = Radius.circular(trackHeight / 2);
    final top = centreY - trackHeight / 2;
    final bottom = centreY + trackHeight / 2;

    canvas.drawRRect(
      RRect.fromLTRBR(left, top, right, bottom, radius),
      Paint()..color = trackColor,
    );
    if (thumbX > left) {
      canvas.drawRRect(
        RRect.fromLTRBR(left, top, math.max(thumbX, left), bottom, radius),
        Paint()..color = activeColor,
      );
    }
    CupertinoThumbPainter(color: thumbColor).paint(
      canvas,
      Rect.fromCircle(center: Offset(thumbX, centreY), radius: thumbRadius),
    );
  }

  @override
  bool shouldRepaint(_AriaSliderPainter old) =>
      old.value != value ||
      old.activeColor != activeColor ||
      old.trackColor != trackColor ||
      old.thumbColor != thumbColor ||
      old.trackHeight != trackHeight ||
      old.thumbRadius != thumbRadius;
}
