import 'package:aria/ui/root_shell.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The bug: five tab Navigators inside an IndexedStack, no back handling
  // anywhere, so Android's back press reached the root navigator (one route)
  // and quit the app from any screen.
  test('a pushed screen pops first', () {
    expect(shellBackAction(canPop: true, index: 0), ShellBackAction.popTab);
    expect(shellBackAction(canPop: true, index: 4), ShellBackAction.popTab);
  });

  test('the root of a non-Home tab goes Home instead of exiting', () {
    for (final index in [1, 2, 3, 4]) {
      expect(
        shellBackAction(canPop: false, index: index),
        ShellBackAction.goHome,
      );
    }
  });

  test('Home at its root is the only place back leaves the app', () {
    expect(shellBackAction(canPop: false, index: 0), ShellBackAction.exit);
  });

  test('iOS never tries to exit the app from Home', () {
    expect(
      shellBackAction(canPop: false, index: 0, ios: true),
      isNot(ShellBackAction.exit),
    );
    expect(
      shellBackAction(canPop: false, index: 3, ios: true),
      ShellBackAction.goHome,
    );
    expect(
      shellBackAction(canPop: true, index: 0, ios: true),
      ShellBackAction.popTab,
    );
  });
}
