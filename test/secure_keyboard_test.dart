import 'package:ccgram/ui/widgets/secure_keyboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<StringBuffer> pump(WidgetTester tester, {VoidCallback? onSubmit}) async {
    final typed = StringBuffer();
    tester.view.physicalSize = const Size(1206, 2622);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: SecureKeyboard(
            onInsert: typed.write,
            onBackspace: () {
              final s = typed.toString();
              typed.clear();
              if (s.isNotEmpty) typed.write(s.substring(0, s.length - 1));
            },
            onSubmit: onSubmit ?? () {},
            submitLabel: '登录',
          ),
        ),
      ),
    );
    return typed;
  }

  testWidgets('types letters, one-shot shift, digits, symbols and backspace', (tester) async {
    final typed = await pump(tester);
    await tester.tap(find.text('a'));
    await tester.tap(find.byIcon(Icons.arrow_upward)); // shift applies to one letter
    await tester.pump();
    await tester.tap(find.text('B'));
    await tester.pump();
    await tester.tap(find.text('c'));
    expect(typed.toString(), 'aBc');

    await tester.tap(find.text('123'));
    await tester.pump();
    await tester.tap(find.text('7'));
    await tester.tap(find.text('@'));
    await tester.tap(find.text('#+='));
    await tester.pump();
    await tester.tap(find.text('_'));
    await tester.tap(find.text('~'));
    expect(typed.toString(), 'aBc7@_~');

    await tester.tap(find.byIcon(Icons.backspace_outlined));
    expect(typed.toString(), 'aBc7@_');
    await tester.tap(find.text('空格'));
    expect(typed.toString(), 'aBc7@_ ');
  });

  testWidgets('caps lock stays on, and the submit key reports', (tester) async {
    var submitted = 0;
    final typed = await pump(tester, onSubmit: () => submitted++);
    await tester.longPress(find.byIcon(Icons.arrow_upward));
    await tester.pump();
    await tester.tap(find.text('Q'));
    await tester.pump();
    await tester.tap(find.text('W'));
    expect(typed.toString(), 'QW');
    await tester.tap(find.text('登录'));
    expect(submitted, 1);
  });

  testWidgets('every printable ASCII symbol can be reached', (tester) async {
    final typed = await pump(tester);
    await tester.tap(find.text('123'));
    await tester.pump();
    for (final c in '1234567890-/:;()\$&@".,?!\''.split('')) {
      await tester.tap(find.text(c));
    }
    await tester.tap(find.text('#+='));
    await tester.pump();
    for (final c in '[]{}#%^*+=_\\|~<>`'.split('')) {
      await tester.tap(find.text(c));
    }
    final got = typed.toString().split('').toSet();
    for (final code in List.generate(94, (i) => i + 33)) {
      final ch = String.fromCharCode(code);
      if (RegExp(r'[A-Za-z]').hasMatch(ch)) continue;
      expect(got.contains(ch), isTrue, reason: 'missing "$ch"');
    }
  });
}
