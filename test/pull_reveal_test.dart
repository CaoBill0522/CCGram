// The stories over the chat list stay out of sight: only pulling the list
// down, holding it a moment and letting go brings them out. A light pull does
// not; scrolled off, they are put away again. The pull buzzes under the
// finger, and knocks once when it is far enough.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/pull_haptics.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/core/stores.dart';
import 'package:ccgram/ui/home/chat_list.dart';
import 'package:ccgram/ui/stories/stories_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;
  final haptics = <String>[];

  /// What the pull played: 'start', 'tension', 'stop', 'knock'.
  final feel = <String>[];
  final tensions = <double>[];

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('pull');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    haptics.clear();
    feel.clear();
    tensions.clear();
    PullHaptics.override = (method, tension) {
      feel.add(method);
      if (tension != null) tensions.add(tension);
    };
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') haptics.add('${call.arguments}');
      return null;
    });
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    Extras.instance = Extras(prefs);
    App.settings = AppSettings(prefs);
    App.ai = AiService(AppConfig(), App.settings);
    session = await Session.startDemo('demo', AppConfig(), App.settings);
    await pumpEventQueue();
  });
  tearDown(() {
    PullHaptics.override = null;
    dir.deleteSync(recursive: true);
  });

  final list = find.byType(ListView).first;
  final bar = find.text('我的快拍');

  Future<void> show(WidgetTester tester, {Set<QuickFilter> filters = const {}}) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(App.settings, Brightness.light),
        home: Scaffold(
          body: ChatListView(
            session: session,
            listKey: const ChatListKey.main(),
            filters: filters,
            pullHeader: StoriesBar(session: session),
            pullExtent: StoriesBar.height,
          ),
        ),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> rest(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  double offset(WidgetTester tester) => tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;

  /// Pulls the list down and keeps the finger there for [hold].
  Future<TestGesture> pull(WidgetTester tester, {required Duration hold}) async {
    final gesture = await tester.startGesture(tester.getCenter(list));
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(0, 40));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(hold);
    return gesture;
  }

  Future<void> open(WidgetTester tester) async {
    final gesture = await pull(tester, hold: const Duration(milliseconds: 300));
    await gesture.up();
    await rest(tester);
  }

  testWidgets('out of sight at rest; a quick pull, however far, buzzes but brings nothing out', (tester) async {
    await show(tester);
    expect(bar, findsNothing);

    await tester.drag(list, const Offset(0, 320));
    await rest(tester);
    expect(bar, findsNothing);
    expect(offset(tester), closeTo(0, 0.5));
    expect(feel, isNot(contains('knock')));
    feel.clear();
    tensions.clear();

    // Pulled far, but let go at once: no pause, no stories.
    final gesture = await pull(tester, hold: const Duration(milliseconds: 60));
    expect(bar, findsOneWidget, reason: 'peeking while the finger pulls');
    expect(feel.first, 'start', reason: 'the buzz under the finger');
    expect(feel, contains('tension'));
    expect(tensions.last, greaterThan(tensions.first), reason: 'tighter the further it is pulled');
    expect(feel, isNot(contains('stop')));
    await gesture.up();
    expect(feel.last, 'stop', reason: 'the finger gone, so is the buzz');
    await rest(tester);
    expect(bar, findsNothing);
    expect(offset(tester), closeTo(0, 0.5));
    expect(feel, isNot(contains('knock')), reason: 'not held: no knock');
    expect(haptics, isEmpty, reason: 'nothing through the system’s own taps');
  });

  testWidgets('pulled down and held a moment: a knock; let go, the stories come out at the top of the list', (tester) async {
    await show(tester);
    await open(tester);
    expect(bar, findsOneWidget);
    expect(
      find.descendant(of: list, matching: find.byType(StoriesBar)),
      findsOneWidget,
      reason: 'part of the list now',
    );
    expect(offset(tester), closeTo(0, 0.5));
    expect(tester.getTopLeft(find.byType(StoriesBar)).dy, closeTo(0, 0.5));
    expect(feel.where((m) => m == 'knock'), hasLength(1), reason: 'one knock, when it was far enough');
    expect(feel.first, 'start');
    expect(feel.last, 'knock', reason: 'the buzz ends in the knock, and nothing after it');
  });

  testWidgets('pulled far and held, then let back up before letting go: nothing', (tester) async {
    await show(tester);
    final gesture = await pull(tester, hold: const Duration(milliseconds: 300));
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(0, -40));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await rest(tester);
    expect(bar, findsNothing);
    expect(feel.where((m) => m == 'knock'), hasLength(1));
    expect(feel.last, 'stop', reason: 'let back up: the buzz again, until the list is back');
  });

  testWidgets('scrolled off, they are put away; a light pull does not bring them back', (tester) async {
    await show(tester);
    await open(tester);
    final first = find.text('林 晓彤').first;
    await tester.drag(list, const Offset(0, -260));
    await rest(tester);
    expect(bar, findsNothing);
    final scrolled = offset(tester);

    // Back to the top: the first chat, no stories.
    await tester.drag(list, Offset(0, scrolled + 40));
    await rest(tester);
    expect(offset(tester), closeTo(0, 0.5));
    expect(bar, findsNothing);
    expect(tester.getTopLeft(first).dy, lessThan(40));
    expect(feel.where((m) => m == 'knock'), hasLength(1), reason: 'only the one that brought them out');
  });

  testWidgets('never left half out: a little way it comes back, further it goes', (tester) async {
    await show(tester);
    await open(tester);
    await tester.timedDrag(list, const Offset(0, -45), const Duration(milliseconds: 600));
    await rest(tester);
    expect(offset(tester), closeTo(0, 0.5), reason: 'back out in full');
    expect(bar, findsOneWidget);

    await tester.timedDrag(list, const Offset(0, -85), const Duration(milliseconds: 600));
    await rest(tester);
    expect(bar, findsNothing, reason: 'put away');
    expect(offset(tester), closeTo(0, 0.5));
  });

  testWidgets('a list too short to scroll can still put them away', (tester) async {
    await show(tester, filters: {QuickFilter.bot});
    expect(tester.state<ScrollableState>(find.byType(Scrollable).first).position.maxScrollExtent, 0);
    await open(tester);
    expect(bar, findsOneWidget);
    await tester.drag(list, const Offset(0, -200));
    await rest(tester);
    expect(bar, findsNothing);
    expect(offset(tester), closeTo(0, 0.5));
  });
}
