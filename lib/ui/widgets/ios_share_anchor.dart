import 'package:flutter/widgets.dart';

/// Global rect of a widget, or null before it has been laid out.
///
/// `share_plus` needs this in global coordinates to anchor its iPad/Mac
/// popover; local coordinates would place the popover at the wrong corner.
Rect? globalRectOf(BuildContext context) {
  final render = context.findRenderObject();
  if (render is! RenderBox || !render.hasSize || !render.attached) return null;
  final offset = render.localToGlobal(Offset.zero);
  return offset & render.size;
}
