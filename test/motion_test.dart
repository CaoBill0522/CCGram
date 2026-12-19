import 'package:ccgram/ui/widgets/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('listMoves', () {
    test('a row that jumps to the top fades in; the ones it passed glide down', () {
      final m = listMoves(['a', 'b', 'c', 'x', 'd'], ['x', 'a', 'b', 'c', 'd']);
      expect(m.jumped, {'x'});
      expect(m.shifted, {'a': -1, 'b': -1, 'c': -1});
    });

    test('a row that drops further down: the ones below it glide up', () {
      final m = listMoves(['x', 'a', 'b', 'c'], ['a', 'b', 'x', 'c']);
      expect(m.jumped, {'x'});
      expect(m.shifted, {'a': 1, 'b': 1});
    });

    test('a removed row: the ones below close the gap', () {
      final m = listMoves(['a', 'b', 'c', 'd'], ['a', 'c', 'd']);
      expect(m.jumped, isEmpty);
      expect(m.shifted, {'c': 1, 'd': 1});
    });

    test('a new row among the old ones', () {
      final m = listMoves(['a', 'b'], ['n', 'a', 'b']);
      expect(m.jumped, {'n'});
      expect(m.shifted, {'a': -1, 'b': -1});
    });

    test('rows loaded further down, or the first ones, do not move anything', () {
      expect(listMoves(['a', 'b'], ['a', 'b', 'c', 'd']).jumped, isEmpty);
      expect(listMoves(['a', 'b'], ['a', 'b', 'c', 'd']).shifted, isEmpty);
      expect(listMoves(<String>[], ['a', 'b']).jumped, isEmpty);
      expect(listMoves(['a', 'b'], ['a', 'b']).shifted, isEmpty);
    });
  });

  double opacityOf(WidgetTester tester, Finder f) => tester.widget<Opacity>(find.ancestor(of: f, matching: find.byType(Opacity)).first).opacity;

  testWidgets('Appear: without a start time it is simply there', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Appear(child: Text('hi')),
      ),
    );
    expect(opacityOf(tester, find.text('hi')), 1);
  });

  testWidgets('Appear: fades and grows in, then stays', (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Column(
          children: [
            Appear(
              since: DateTime.now(),
              grow: true,
              child: const SizedBox(height: 50, child: Text('hi')),
            ),
          ],
        ),
      ),
    );
    expect(opacityOf(tester, find.text('hi')), lessThan(0.5));
    expect(tester.getSize(find.byType(Appear)).height, lessThan(25));
    await tester.pumpAndSettle();
    expect(opacityOf(tester, find.text('hi')), 1);
    expect(tester.getSize(find.byType(Appear)).height, 50);
  });

  testWidgets('Appear: a start long past shows it at once', (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Appear(since: DateTime.now().subtract(const Duration(seconds: 5)), child: const Text('hi')),
      ),
    );
    expect(opacityOf(tester, find.text('hi')), 1);
  });

  testWidgets('Appear: rebuilt with "now" each time, it still plays only once', (tester) async {
    // A page that passes the time of each build, as the chat's message list does:
    // typing a letter rebuilds it, and it must not fade out and in again.
    Widget page() => Directionality(
      textDirection: TextDirection.ltr,
      child: Appear(since: DateTime.now(), child: const Text('hi')),
    );
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(opacityOf(tester, find.text('hi')), 1);

    for (var i = 0; i < 3; i++) {
      await tester.pumpWidget(page());
      await tester.pump(const Duration(milliseconds: 16));
      expect(opacityOf(tester, find.text('hi')), 1, reason: 'a rebuild does not flash it');
    }
  });

  testWidgets('Appear with replay: a later start plays it again; the same one does not', (tester) async {
    Widget page(DateTime? since) => Directionality(
      textDirection: TextDirection.ltr,
      child: Appear(key: const ValueKey('row'), since: since, replay: true, child: const Text('hi')),
    );
    await tester.pumpWidget(page(null));
    expect(opacityOf(tester, find.text('hi')), 1);

    final moved = DateTime.now();
    await tester.pumpWidget(page(moved));
    await tester.pump(const Duration(milliseconds: 16));
    expect(opacityOf(tester, find.text('hi')), lessThan(0.5), reason: 'the kept row fades in again at its new place');
    await tester.pumpAndSettle();

    await tester.pumpWidget(page(moved));
    await tester.pump(const Duration(milliseconds: 16));
    expect(opacityOf(tester, find.text('hi')), 1, reason: 'rebuilt with the same start: nothing to play');
  });

  testWidgets('Reveal folds open and away', (tester) async {
    Widget page(bool open) => Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: [Reveal(child: open ? const SizedBox(height: 40, child: Text('bar')) : null)],
      ),
    );
    await tester.pumpWidget(page(false));
    expect(find.text('bar'), findsNothing);

    await tester.pumpWidget(page(true));
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.getSize(find.byType(Reveal)).height, inExclusiveRange(0, 40));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(Reveal)).height, 40);

    // Folding away still shows what was there until it is gone.
    await tester.pumpWidget(page(false));
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.text('bar'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('bar'), findsNothing);
  });

  testWidgets('FadeThroughStack keeps each tab as it was', (tester) async {
    Widget page(int index) => MaterialApp(
      home: FadeThroughStack(
        index: index,
        children: const [
          _Counter(key: ValueKey(0)),
          Text('second'),
        ],
      ),
    );
    await tester.pumpWidget(page(0));
    await tester.tap(find.text('0'));
    await tester.pump();
    expect(find.text('1'), findsOneWidget);

    await tester.pumpWidget(page(1));
    await tester.pumpAndSettle();
    await tester.pumpWidget(page(0));
    await tester.pumpAndSettle();
    expect(find.text('1'), findsOneWidget, reason: 'the first tab kept its count');
  });
}

class _Counter extends StatefulWidget {
  const _Counter({super.key});

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int _n = 0;

  @override
  Widget build(BuildContext context) => GestureDetector(onTap: () => setState(() => _n++), child: Text('$_n'));
}
