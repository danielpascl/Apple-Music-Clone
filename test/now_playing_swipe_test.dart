import 'package:aria/ui/screens/now_playing.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('swipeAxisFor', () {
    test('ignores movement under the slop threshold', () {
      expect(swipeAxisFor(const Offset(8, 8)), isNull);
      expect(swipeAxisFor(const Offset(0, 0)), isNull);
    });

    test('reads a downward drag as vertical', () {
      expect(swipeAxisFor(const Offset(4, 60)), Axis.vertical);
      expect(swipeAxisFor(const Offset(0, 200)), Axis.vertical);
    });

    test('reads a sideways drag as horizontal', () {
      expect(swipeAxisFor(const Offset(-120, 8)), Axis.horizontal);
      expect(swipeAxisFor(const Offset(90, -30)), Axis.horizontal);
    });

    test('locks a diagonal drag to its dominant axis', () {
      expect(swipeAxisFor(const Offset(40, 41)), Axis.vertical);
      expect(swipeAxisFor(const Offset(41, 40)), Axis.horizontal);
    });
  });

  group('skipFor', () {
    test('a fast flick left is next', () {
      expect(skipFor(-900), SwipeSkip.next);
    });

    test('a fast flick right is previous', () {
      expect(skipFor(900), SwipeSkip.previous);
    });

    test('slow drags do not skip', () {
      expect(skipFor(-120), SwipeSkip.none);
      expect(skipFor(120), SwipeSkip.none);
      expect(skipFor(0), SwipeSkip.none);
    });

    test('the threshold is exclusive', () {
      expect(skipFor(-300), SwipeSkip.none);
      expect(skipFor(-301), SwipeSkip.next);
      expect(skipFor(301), SwipeSkip.previous);
    });
  });

  group('skipForDrag', () {
    test('a long slow swipe skips once past the fraction', () {
      expect(skipForDrag(-120, width: 400), SwipeSkip.next);
      expect(skipForDrag(120, width: 400), SwipeSkip.previous);
    });

    test('a short drag does not skip', () {
      expect(skipForDrag(-80, width: 400), SwipeSkip.none);
      expect(skipForDrag(80, width: 400), SwipeSkip.none);
    });

    test('an unknown width never skips', () {
      expect(skipForDrag(-400, width: 0), SwipeSkip.none);
    });
  });

  group('resolveSkip', () {
    test('a flick wins even when the travel was short', () {
      expect(
        resolveSkip(velocity: -900, distance: -10, width: 400),
        SwipeSkip.next,
      );
    });

    test('a slow long swipe still skips', () {
      expect(
        resolveSkip(velocity: -40, distance: -160, width: 400),
        SwipeSkip.next,
      );
    });

    test('a small slow drag does nothing', () {
      expect(
        resolveSkip(velocity: -40, distance: -20, width: 400),
        SwipeSkip.none,
      );
    });
  });
}
