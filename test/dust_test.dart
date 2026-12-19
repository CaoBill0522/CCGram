import 'package:ccgram/ui/widgets/dust.dart';
import 'package:ccgram/ui/widgets/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(bool leaving, {bool fold = true}) => MaterialApp(
  home: Scaffold(
    body: Column(
      children: [
        DustOut(
          leaving: leaving,
          fold: fold,
          child: Container(key: const Key('box'), width: 200, height: 60, color: Colors.blue),
        ),
        const SizedBox(key: Key('below'), height: 10),
      ],
    ),
  ),
);

void main() {
  testWidgets('a leaving message breaks up, then folds its room shut', (tester) async {
    await tester.pumpWidget(_host(false));
    expect(tester.getTopLeft(find.byKey(const Key('below'))).dy, 60);

    await tester.pumpWidget(_host(true));
    await tester.pump(); // the picture is taken after this frame
    expect(find.byType(CustomPaint), findsWidgets);
    await tester.pump(const Duration(milliseconds: 300));
    // Still taking its room while the dust drifts off.
    expect(tester.getTopLeft(find.byKey(const Key('below'))).dy, 60);

    await tester.pump(const Duration(milliseconds: 800));
    expect(tester.getTopLeft(find.byKey(const Key('below'))).dy, 0);
  });

  testWidgets('without folding, a leaving chat row keeps its room', (tester) async {
    await tester.pumpWidget(_host(true, fold: false));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1100));
    expect(tester.getTopLeft(find.byKey(const Key('below'))).dy, 60);
  });

  testWidgets('it does not react to taps while leaving', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: DustOut(
          leaving: true,
          child: GestureDetector(onTap: () => taps++, child: const SizedBox(width: 100, height: 100)),
        ),
      ),
    );
    await tester.tap(find.byType(GestureDetector), warnIfMissed: false);
    expect(taps, 0);
  });

  testWidgets('a reaction count rolls to its new number, then shows only that', (tester) async {
    Widget count(int n) => MaterialApp(
      home: Center(child: RollingCount(count: n, text: '$n')),
    );
    await tester.pumpWidget(count(2));
    await tester.pumpWidget(count(3));
    await tester.pump(const Duration(milliseconds: 60));
    // Both while it rolls: the old one going up and out, the new one coming in.
    expect(find.text('2'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(tester.getCenter(find.text('3')).dy, greaterThan(tester.getCenter(find.text('2')).dy), reason: 'a bigger number comes in from below');
    await tester.pumpAndSettle();
    expect(find.text('2'), findsNothing);
    expect(find.text('3'), findsOneWidget);
  });
}
