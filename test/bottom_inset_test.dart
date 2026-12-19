import 'package:ccgram/ui/chat/bottom_inset.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

/// A chat-like list: newest at the bottom, [bottom] of room under it, recorded
/// as the chat page does, while building.
class _Chat extends StatefulWidget {
  const _Chat({required this.bottom, required this.at, this.controller, this.follow = true});

  final double bottom;
  final int at;
  final ItemScrollController? controller;
  final bool follow;

  @override
  State<_Chat> createState() => _ChatState();
}

class _ChatState extends State<_Chat> {
  final _inset = BottomInset();
  double? _bottom;

  @override
  Widget build(BuildContext context) {
    if (_bottom != null && _bottom != widget.bottom) _inset.moved(widget.bottom - _bottom!);
    _bottom = widget.bottom;
    return MaterialApp(
      home: ScrollablePositionedList.builder(
        reverse: true,
        itemCount: 60,
        initialScrollIndex: widget.at,
        initialAlignment: widget.at > 0 ? 0.5 : 0,
        itemScrollController: widget.controller,
        physics: widget.follow ? FollowBottomInset(_inset) : null,
        padding: EdgeInsets.only(bottom: widget.bottom),
        itemBuilder: (context, i) => SizedBox(height: 40, child: Text('m$i')),
      ),
    );
  }
}

void main() {
  double bottomOf(WidgetTester tester, String text) => tester.getBottomLeft(find.text(text)).dy;

  testWidgets('messages rise with the room under them when the list was opened further up', (tester) async {
    await tester.pumpWidget(const _Chat(bottom: 100, at: 20));
    final before = bottomOf(tester, 'm18');
    // The keyboard coming up, a frame at a time.
    for (final bottom in [160.0, 280.0, 400.0]) {
      await tester.pumpWidget(_Chat(bottom: bottom, at: 20));
    }
    expect(bottomOf(tester, 'm18'), moreOrLessEquals(before - 300, epsilon: 0.5));
    // And going away again.
    await tester.pumpWidget(const _Chat(bottom: 100, at: 20));
    expect(bottomOf(tester, 'm18'), moreOrLessEquals(before, epsilon: 0.5));
  });

  testWidgets('without it the keyboard comes up over them', (tester) async {
    await tester.pumpWidget(const _Chat(bottom: 100, at: 20, follow: false));
    final before = bottomOf(tester, 'm20');
    await tester.pumpWidget(const _Chat(bottom: 400, at: 20, follow: false));
    expect(bottomOf(tester, 'm20'), moreOrLessEquals(before, epsilon: 0.5));
  });

  testWidgets('positioned on the newest message they move once, not twice', (tester) async {
    await tester.pumpWidget(const _Chat(bottom: 100, at: 0));
    final before = bottomOf(tester, 'm0');
    expect(before, moreOrLessEquals(600 - 100, epsilon: 0.5));
    await tester.pumpWidget(const _Chat(bottom: 400, at: 0));
    expect(bottomOf(tester, 'm0'), moreOrLessEquals(before - 300, epsilon: 0.5));
  });

  testWidgets('a change that is not the room\'s leaves the list where it is', (tester) async {
    final controller = ItemScrollController();
    await tester.pumpWidget(_Chat(bottom: 100, at: 20, controller: controller));
    // Jumping elsewhere moves the list's ends; no room changed.
    controller.jumpTo(index: 30, alignment: 0.5);
    await tester.pump();
    expect(bottomOf(tester, 'm30'), moreOrLessEquals(300, epsilon: 0.5));
  });

  testWidgets('messages follow while the list is being dragged', (tester) async {
    await tester.pumpWidget(const _Chat(bottom: 400, at: 20));
    final before = bottomOf(tester, 'm24');
    final drag = await tester.startGesture(const Offset(200, 200));
    await drag.moveBy(const Offset(0, 30));
    await drag.moveBy(const Offset(0, 30));
    await tester.pumpWidget(const _Chat(bottom: 250, at: 20));
    await drag.moveBy(const Offset(0, 20));
    await tester.pumpWidget(const _Chat(bottom: 100, at: 20));
    await drag.up();
    // Down by the drag (less the slop that began it) and by the room given back.
    final moved = bottomOf(tester, 'm24') - before;
    expect(moved, greaterThan(300 + 40));
    expect(moved, lessThanOrEqualTo(300 + 80));
  });
}
