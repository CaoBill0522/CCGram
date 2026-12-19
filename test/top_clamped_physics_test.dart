import 'package:ccgram/ui/widgets/glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ScrollController controller;

  Future<void> show(WidgetTester tester) async {
    controller = ScrollController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ListView(
          controller: controller,
          physics: const TopClampedScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
          children: [for (var i = 0; i < 30; i++) SizedBox(height: 60, child: Text('$i'))],
        ),
      ),
    );
  }

  testWidgets('cannot be pulled down past the top', (tester) async {
    await show(tester);
    final gesture = await tester.startGesture(tester.getCenter(find.text('2')));
    await gesture.moveBy(const Offset(0, 200));
    await tester.pump();
    expect(controller.offset, 0);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.offset, 0);
  });

  testWidgets('a fling back up stops at the top instead of overshooting', (tester) async {
    await show(tester);
    controller.jumpTo(300);
    await tester.pump();
    await tester.fling(find.text('8'), const Offset(0, 600), 3000);
    var lowest = controller.offset;
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (controller.offset < lowest) lowest = controller.offset;
    }
    expect(lowest, greaterThanOrEqualTo(0));
  });

  testWidgets('the end still bounces', (tester) async {
    await show(tester);
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();
    final gesture = await tester.startGesture(tester.getCenter(find.text('25')));
    await gesture.moveBy(const Offset(0, -150));
    await tester.pump();
    expect(controller.offset, greaterThan(controller.position.maxScrollExtent));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.offset, controller.position.maxScrollExtent);
  });
}
