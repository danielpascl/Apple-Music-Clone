import 'package:aria/ui/widgets/aria_slider.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';

/// Pumps an [AriaSlider] of a known width so hit positions are predictable.
Future<Rect> pumpSlider(
  WidgetTester tester, {
  required ValueChanged<double>? onChanged,
  ValueChanged<double>? onChangeEnd,
  VoidCallback? onChangeStart,
  double value = 0.2,
}) async {
  await tester.pumpWidget(
    CupertinoApp(
      home: Center(
        child: SizedBox(
          width: 400,
          child: AriaSlider(
            value: value,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
            onChangeStart: onChangeStart,
          ),
        ),
      ),
    ),
  );
  return tester.getRect(find.byType(AriaSlider));
}

void main() {
  // Regression: CupertinoSlider only hit-tests a thumb-sized window, so tapping
  // or dragging the rest of the track did nothing and the scrubber read as
  // locked. Every point on the bar must register.
  group('AriaSlider hit testing', () {
    testWidgets('a tap far from the thumb seeks to that point', (tester) async {
      final changes = <double>[];
      final ends = <double>[];
      final rect = await pumpSlider(
        tester,
        onChanged: changes.add,
        onChangeEnd: ends.add,
      );

      await tester.tapAt(rect.center);
      await tester.pump();

      expect(changes, isNotEmpty);
      expect(changes.last, closeTo(0.5, 0.02));
      expect(ends.single, closeTo(0.5, 0.02));
    });

    testWidgets('a tap near the left edge is zero and near the right is one', (
      tester,
    ) async {
      final ends = <double>[];
      final rect = await pumpSlider(
        tester,
        onChanged: (_) {},
        onChangeEnd: ends.add,
      );

      await tester.tapAt(Offset(rect.left + 8, rect.center.dy));
      await tester.pump();
      expect(ends.last, closeTo(0.0, 0.02));

      await tester.tapAt(Offset(rect.right - 8, rect.center.dy));
      await tester.pump();
      expect(ends.last, closeTo(1.0, 0.02));
    });

    testWidgets('a drag starting away from the thumb tracks the finger', (
      tester,
    ) async {
      final changes = <double>[];
      final ends = <double>[];
      var starts = 0;
      final rect = await pumpSlider(
        tester,
        onChanged: changes.add,
        onChangeEnd: ends.add,
        onChangeStart: () => starts++,
      );

      // Start at 25% and drag to 75% — entirely outside the thumb's grab area.
      final from = Offset(rect.left + rect.width * 0.25, rect.center.dy);
      final to = Offset(rect.left + rect.width * 0.75, rect.center.dy);
      final gesture = await tester.startGesture(from);
      await tester.pump();
      // Feed the drag in steps, like a real finger (a single teleporting move
      // is swallowed whole by the recogniser's slop).
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(Offset((to.dx - from.dx) / 10, 0));
        await tester.pump();
      }
      await gesture.up();
      await tester.pump();

      expect(starts, 1);
      expect(changes.first, closeTo(0.25, 0.03));
      expect(changes.last, closeTo(0.75, 0.03));
      expect(ends.single, closeTo(0.75, 0.03));
    });

    testWidgets('a drag on the track does not leak to an ancestor swipe', (
      tester,
    ) async {
      // Now Playing wraps the page in a horizontal-drag recogniser that skips
      // tracks; scrubbing must win that arena.
      var sliderChanges = 0;
      var ancestorDrags = 0;
      await tester.pumpWidget(
        CupertinoApp(
          home: Center(
            child: GestureDetector(
              onHorizontalDragEnd: (_) => ancestorDrags++,
              child: SizedBox(
                width: 400,
                child: AriaSlider(
                  value: 0.2,
                  onChanged: (_) => sliderChanges++,
                ),
              ),
            ),
          ),
        ),
      );
      final rect = tester.getRect(find.byType(AriaSlider));

      final gesture = await tester.startGesture(
        Offset(rect.left + rect.width * 0.3, rect.center.dy),
      );
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(20, 0));
        await tester.pump();
      }
      await gesture.up();
      await tester.pump();

      expect(sliderChanges, greaterThan(0));
      expect(ancestorDrags, 0);
    });

    testWidgets('a disabled slider ignores pointers', (tester) async {
      var ends = 0;
      final rect = await pumpSlider(
        tester,
        onChanged: null,
        onChangeEnd: (_) => ends++,
      );

      await tester.tapAt(rect.center);
      final gesture = await tester.startGesture(
        rect.centerLeft + const Offset(20, 0),
      );
      await gesture.moveBy(const Offset(120, 0));
      await gesture.up();
      await tester.pump();

      expect(ends, 0);
    });
  });
}
