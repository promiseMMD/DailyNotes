import 'package:appflowy_editor/src/flutter/scrollable_helpers.dart'
    as appflowy;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('large edge target settles and can reverse direction', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    late ScrollableState scrollable;
    const viewportKey = ValueKey('small-editor-viewport');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              key: viewportKey,
              width: 200,
              height: 100,
              child: SingleChildScrollView(
                controller: controller,
                child: SizedBox(
                  height: 500,
                  child: Builder(
                    builder: (context) {
                      scrollable = Scrollable.of(context);
                      return const SizedBox.expand();
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final scroller = appflowy.EdgeDraggingAutoScroller(
      scrollable,
      velocityScalar: 0.15,
      minimumAutoScrollDelta: 0.07,
      maxAutoScrollDelta: 3.5,
      animationDuration: Duration.zero,
    );
    final origin = tester.getTopLeft(find.byKey(viewportKey));

    // The 200-pixel edge target cannot fit inside the 100-pixel viewport.
    scroller.startAutoScrollIfNecessary(
      Rect.fromCenter(
        center: origin + const Offset(100, 80),
        width: 200,
        height: 200,
      ),
      duration: Duration.zero,
    );
    await tester.pumpAndSettle();
    expect(scroller.scrolling, isFalse);
    expect(controller.offset, closeTo(30, 0.01));

    // A new drag target must still be able to scroll back in the other
    // direction after the oversized target has settled.
    scroller.startAutoScrollIfNecessary(
      Rect.fromCenter(
        center: origin + const Offset(100, 20),
        width: 200,
        height: 200,
      ),
      duration: Duration.zero,
    );
    await tester.pumpAndSettle();
    expect(scroller.scrolling, isFalse);
    expect(controller.offset, closeTo(0, 0.01));

    // A normally sized target must not overshoot its nearest viewport edge.
    scroller.startAutoScrollIfNecessary(
      Rect.fromCenter(
        center: origin + const Offset(100, 110),
        width: 2,
        height: 2,
      ),
      duration: Duration.zero,
    );
    await tester.pumpAndSettle();
    expect(scroller.scrolling, isFalse);
    expect(controller.offset, closeTo(11, 0.01));
  });
}
