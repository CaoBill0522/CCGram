import 'package:ccgram/ui/widgets/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// Pushes a page while a Hero holding text flies to it, and returns the styles
  /// of the text drawn halfway through the flight.
  Future<List<TextStyle?>> midFlight(WidgetTester tester, HeroFlightShuttleBuilder shuttle) async {
    final nav = GlobalKey<NavigatorState>();
    Widget hero(double size) => Hero(
      tag: 'avatar',
      flightShuttleBuilder: shuttle,
      child: SizedBox.square(dimension: size, child: const Text('林')),
    );
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        home: Scaffold(body: hero(40)),
      ),
    );
    nav.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(body: Center(child: hero(96))),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    return [for (final t in tester.widgetList<RichText>(find.byType(RichText))) t.text.style];
  }

  bool debugUnderline(TextStyle? s) => s?.decoration == TextDecoration.underline && s?.decorationColor == const Color(0xFFFFFF00);

  testWidgets('text flying between pages has no yellow underline', (tester) async {
    final styles = await midFlight(tester, (_, _, _, _, _) => heroShuttle(const Text('林')));
    expect(styles, isNotEmpty);
    expect(styles.where(debugUnderline), isEmpty);
  });

  testWidgets('without it, the flight shows the underline (what the test above guards)', (tester) async {
    final styles = await midFlight(tester, (_, _, _, _, _) => const Text('林'));
    expect(styles.where(debugUnderline), isNotEmpty);
  });
}
