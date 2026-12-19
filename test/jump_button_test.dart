import 'package:ccgram/ui/chat/jump_button.dart';
import 'package:ccgram/ui/widgets/glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Where the chat page puts it: 12 from the right edge of a phone-width screen.
  Future<void> show(WidgetTester tester, int unread) async {
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                right: 12,
                bottom: 12,
                child: JumpButton(unread: unread, onPressed: () {}),
              ),
            ],
          ),
        ),
      ),
    );
  }

  testWidgets('a long unread count stays on screen', (tester) async {
    await show(tester, 12345);
    expect(find.text('999+'), findsOneWidget);
    final count = tester.getRect(find.ancestor(of: find.text('999+'), matching: find.byType(Container)).first);
    expect(count.right, lessThanOrEqualTo(402), reason: 'the count does not run off the right edge');
    final button = tester.getRect(find.byType(GlassButton));
    expect(count.center.dx, closeTo(button.center.dx, 0.5), reason: 'centred above the button');
  });

  testWidgets('no count when everything is read', (tester) async {
    await show(tester, 0);
    expect(find.byType(Text), findsNothing);
  });
}
