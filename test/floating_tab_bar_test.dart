import 'package:ccgram/ui/widgets/glass.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> show(WidgetTester tester, double width, int unread) async {
    tester.view.physicalSize = Size(width, 874);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          extendBody: true,
          bottomNavigationBar: FloatingTabBar(
            selected: 0,
            onSelected: (_) {},
            onSearch: () {},
            tabs: [
              FloatingTab(icon: Icons.chat_bubble_outline, selectedIcon: Icons.chat_bubble, label: '消息', badge: unread),
              const FloatingTab(icon: Icons.people_outline, selectedIcon: Icons.people, label: '通讯录'),
              const FloatingTab(icon: Icons.explore_outlined, selectedIcon: Icons.explore, label: '发现'),
              const FloatingTab(icon: Icons.person_outline, selectedIcon: Icons.person, label: '我'),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final width in [375.0, 402.0, 440.0]) {
    testWidgets('a long unread count stays inside the highlight ($width wide)', (tester) async {
      await show(tester, width, 12345);
      final badge = tester.getRect(find.text('99+'));
      // The highlight sits 4 inside the first tab, which is a quarter of the capsule.
      final capsule = tester.getRect(find.byType(Glass).first);
      final tab = Rect.fromLTWH(capsule.left, capsule.top, capsule.width / 4, capsule.height).deflate(4);
      final pill = tester.getRect(find.ancestor(of: find.text('99+'), matching: find.byType(Container)).first);
      expect(tab.contains(pill.topLeft) && tab.contains(pill.bottomRight), isTrue, reason: 'badge $pill, highlight $tab');
      expect(badge.isEmpty, isFalse);
    });
  }

  testWidgets('a short count sits on the icon\'s upper right', (tester) async {
    await show(tester, 402, 4);
    final icon = tester.getRect(find.byIcon(Icons.chat_bubble));
    final pill = tester.getRect(find.ancestor(of: find.text('4'), matching: find.byType(Container)).first);
    expect(pill.left, greaterThan(icon.center.dx));
    expect(pill.top, lessThan(icon.center.dy));
  });

  testWidgets('no count when everything is read', (tester) async {
    await show(tester, 402, 0);
    expect(find.text('0'), findsNothing);
  });

  testWidgets('holding a tab offers its actions in bubbles; one runs and they close', (tester) async {
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final ran = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          extendBody: true,
          bottomNavigationBar: FloatingTabBar(
            selected: 0,
            onSelected: (_) {},
            tabs: [
              FloatingTab(
                icon: Icons.chat_bubble_outline,
                selectedIcon: Icons.chat_bubble,
                label: '消息',
                actions: () => [
                  TabAction(icon: Icons.mark_chat_unread_outlined, label: '定位未读消息', onTap: () => ran.add('locate')),
                  TabAction(icon: Icons.done_all, label: '全部已读', onTap: () => ran.add('read')),
                ],
              ),
              const FloatingTab(icon: Icons.chat_outlined, selectedIcon: Icons.chat, label: '其他'),
              FloatingTab(
                icon: Icons.person_outline,
                selectedIcon: Icons.person,
                label: '我',
                actions: () => [TabAction(leading: const SizedBox.square(dimension: 28), label: '另一个名字相当长的账号', onTap: () => ran.add('switch'))],
              ),
            ],
          ),
        ),
      ),
    );
    // A tab without actions offers nothing.
    await tester.longPress(find.text('其他'));
    await tester.pumpAndSettle();
    expect(find.text('全部已读'), findsNothing);

    // At the right end of the bar, the bubbles line up on the right and stay on screen.
    await tester.longPress(find.text('我'));
    await tester.pumpAndSettle();
    final account = tester.getRect(find.ancestor(of: find.text('另一个名字相当长的账号'), matching: find.byType(TabActionBubble)).first);
    expect(account.right, lessThanOrEqualTo(402));
    expect(account.right, closeTo(tester.getRect(find.ancestor(of: find.text('我'), matching: find.byType(GestureDetector)).first).right, 1));
    await tester.tap(find.text('另一个名字相当长的账号'));
    await tester.pumpAndSettle();
    expect(ran, ['switch']);
    ran.clear();

    await tester.longPress(find.text('消息'));
    await tester.pumpAndSettle();
    expect(find.text('定位未读消息'), findsOneWidget);
    expect(find.text('全部已读'), findsOneWidget);
    // Above the tab bar, not over it.
    expect(tester.getRect(find.text('全部已读')).bottom, lessThan(tester.getRect(find.text('消息')).top));

    await tester.tap(find.text('全部已读'));
    await tester.pumpAndSettle();
    expect(ran, ['read']);
    expect(find.text('定位未读消息'), findsNothing);

    // Tapping elsewhere closes them without running anything.
    await tester.longPress(find.text('消息'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(200, 200));
    await tester.pumpAndSettle();
    expect(find.text('定位未读消息'), findsNothing);
    expect(ran, ['read']);
  });

  group('holding a tab and sliding', () {
    late List<String> ran;
    Future<void> bar(WidgetTester tester) async {
      tester.view.physicalSize = const Size(402, 874);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      ran = [];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            extendBody: true,
            bottomNavigationBar: FloatingTabBar(
              selected: 0,
              onSelected: (_) {},
              tabs: [
                FloatingTab(
                  icon: Icons.chat_bubble_outline,
                  selectedIcon: Icons.chat_bubble,
                  label: '消息',
                  actions: () => [
                    TabAction(icon: Icons.mark_chat_unread_outlined, label: '定位未读消息', onTap: () => ran.add('locate')),
                    TabAction(icon: Icons.done_all, label: '全部已读', onTap: () => ran.add('read')),
                  ],
                ),
                const FloatingTab(icon: Icons.person_outline, selectedIcon: Icons.person, label: '我'),
              ],
            ),
          ),
        ),
      );
    }

    /// Holds 消息 down until its actions are out, and returns the finger.
    Future<TestGesture> hold(WidgetTester tester) async {
      final finger = await tester.startGesture(tester.getCenter(find.text('消息')));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      expect(find.text('全部已读'), findsOneWidget);
      return finger;
    }

    testWidgets('lifting on an action runs it and closes the rest', (tester) async {
      await bar(tester);
      final finger = await hold(tester);
      await finger.moveTo(tester.getCenter(find.text('定位未读消息')));
      await tester.pump();
      await finger.moveTo(tester.getCenter(find.text('全部已读')));
      await tester.pumpAndSettle();
      await finger.up();
      await tester.pumpAndSettle();
      expect(ran, ['read'], reason: 'the one under the finger when it lifted');
      expect(find.text('定位未读消息'), findsNothing);
    });

    testWidgets('lifting off the actions leaves them open to be tapped', (tester) async {
      await bar(tester);
      final finger = await hold(tester);
      await finger.moveTo(const Offset(200, 300));
      await tester.pump();
      await finger.up();
      await tester.pumpAndSettle();
      expect(ran, isEmpty);
      expect(find.text('定位未读消息'), findsOneWidget);
      await tester.tap(find.text('定位未读消息'));
      await tester.pumpAndSettle();
      expect(ran, ['locate']);
      expect(find.text('全部已读'), findsNothing);
    });

    testWidgets('lifting where it was held leaves them open too', (tester) async {
      await bar(tester);
      final finger = await hold(tester);
      await finger.up();
      await tester.pumpAndSettle();
      expect(find.text('全部已读'), findsOneWidget);
      expect(ran, isEmpty);
    });

    testWidgets('the tab can be held again while the bubbles are still going back in', (tester) async {
      await bar(tester);
      final first = await hold(tester);
      await first.up();
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(200, 200));
      await tester.pump(const Duration(milliseconds: 60));
      final again = await hold(tester);
      await again.moveTo(tester.getCenter(find.text('定位未读消息').last));
      await tester.pumpAndSettle();
      await again.up();
      await tester.pumpAndSettle();
      expect(ran, ['locate']);
      expect(find.byType(TabActionBubble), findsNothing);
    });

    testWidgets('sliding from one bubble to another changes neither, only which is tinted', (tester) async {
      await bar(tester);
      final finger = await hold(tester);
      Rect at(String label) => tester.getRect(find.ancestor(of: find.text(label), matching: find.byType(TabActionBubble)));
      final top = at('定位未读消息'), bottom = at('全部已读');
      for (final label in ['定位未读消息', '全部已读', '定位未读消息']) {
        await finger.moveTo(tester.getCenter(find.text(label)));
        await tester.pumpAndSettle();
        expect(at('定位未读消息'), top);
        expect(at('全部已读'), bottom);
        final tinted = {for (final b in tester.widgetList<TabActionBubble>(find.byType(TabActionBubble))) b.action.label: b.highlight};
        expect(tinted[label], 1);
        expect(tinted.values.where((h) => h > 0), hasLength(1));
      }
      // The one above has a background of its own; only the bottom one is liquid.
      final bubbles = tester.widgetList<TabActionBubble>(find.byType(TabActionBubble)).toList();
      expect(bubbles.first.background, isNotNull);
      expect(bubbles.last.background, isNull);
      await finger.up();
      await tester.pumpAndSettle();
      expect(ran, ['locate']);
    });

    testWidgets('the bubbles come out of the tab and go back into it', (tester) async {
      await bar(tester);
      final finger = await tester.startGesture(tester.getCenter(find.text('消息')));
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      // Early on, still close to the bar and not yet readable.
      final early = tester.widget<Opacity>(find.ancestor(of: find.byType(TabActionBubble), matching: find.byType(Opacity)).first).opacity;
      expect(early, lessThan(0.5));
      await tester.pumpAndSettle();
      final settled = tester.widget<Opacity>(find.ancestor(of: find.byType(TabActionBubble), matching: find.byType(Opacity)).first).opacity;
      expect(settled, 1);
      await finger.up();
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(200, 200));
      await tester.pumpAndSettle();
      expect(find.byType(TabActionBubble), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
