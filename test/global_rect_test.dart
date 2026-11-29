import 'package:aria/ui/widgets/ios_share_anchor.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('globalRectOf returns global coordinates after layout', (
    tester,
  ) async {
    late Rect? rect;
    await tester.pumpWidget(
      CupertinoApp(
        home: CupertinoPageScaffold(
          child: Align(
            alignment: Alignment.topLeft,
            child: Builder(
              builder: (context) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  rect = globalRectOf(context);
                });
                return const SizedBox(width: 200, height: 100);
              },
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byType(SizedBox).last),
      Rect.fromLTWH(0, 0, 200, 100),
    );
    expect(rect, isNotNull);
  });
}
