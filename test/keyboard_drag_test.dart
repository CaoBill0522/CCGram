import 'package:ccgram/ui/widgets/keyboard_drag.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A page with a field over a list of rows, as most pages with a field are.
/// [beside] goes between the two.
Widget _page(FocusNode focus, {Widget? beside, int fieldLines = 1}) {
  return DragPutsKeyboardAway(
    child: MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            TextField(focusNode: focus, maxLines: fieldLines),
            ?beside,
            Expanded(
              child: ListView(
                key: const ValueKey('rows'),
                children: [for (var i = 0; i < 60; i++) SizedBox(height: 40, child: Text('row $i'))],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('dragging the list of a page puts the keyboard away', (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(_page(focus));
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isTrue);

    await tester.drag(find.byKey(const ValueKey('rows')), const Offset(0, -120));
    await tester.pump();
    expect(focus.hasFocus, isFalse);
  });

  testWidgets('a list moved by code leaves the keyboard up', (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(_page(focus));
    focus.requestFocus();
    await tester.pump();

    Scrollable.of(tester.element(find.text('row 3'))).position.jumpTo(200);
    await tester.pump();
    expect(focus.hasFocus, isTrue);
  });

  testWidgets('a list that goes with what is typed leaves the keyboard up', (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      _page(
        focus,
        beside: SizedBox(
          height: 120,
          child: KeepsKeyboard(
            child: ListView(
              key: const ValueKey('names'),
              children: [for (var i = 0; i < 20; i++) SizedBox(height: 40, child: Text('name $i'))],
            ),
          ),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();

    await tester.drag(find.byKey(const ValueKey('names')), const Offset(0, -80));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
  });

  testWidgets('a row of things dragged sideways leaves the keyboard up', (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      _page(
        focus,
        beside: SizedBox(
          height: 40,
          child: ListView(
            key: const ValueKey('strip'),
            scrollDirection: Axis.horizontal,
            children: [for (var i = 0; i < 20; i++) SizedBox(width: 120, child: Text('chip $i'))],
          ),
        ),
      ),
    );
    focus.requestFocus();
    await tester.pump();

    await tester.drag(find.byKey(const ValueKey('strip')), const Offset(-200, 0));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
  });

  testWidgets('long text scrolled inside its own field leaves the keyboard up', (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await tester.pumpWidget(_page(focus, fieldLines: 3));
    await tester.enterText(find.byType(TextField), [for (var i = 0; i < 30; i++) 'line $i'].join('\n'));
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    final field = tester.state<EditableTextState>(find.byType(EditableText));
    final before = field.renderEditable.offset.pixels;

    await tester.drag(find.byType(TextField), const Offset(0, -50));
    await tester.pump();
    expect(field.renderEditable.offset.pixels, isNot(before), reason: 'the text itself must have moved');
    expect(focus.hasFocus, isTrue);
  });
}
