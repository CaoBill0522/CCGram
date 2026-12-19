// A channel post's comments: counted under the post, opened as a page of their
// own (the thread in the channel's discussion group), and written to there.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/ui/chat/chat_page.dart';
import 'package:ccgram/ui/widgets/glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('comments');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    Extras.instance = Extras(prefs);
    App.settings = AppSettings(prefs);
    App.ai = AiService(AppConfig(), App.settings);
    session = await Session.startDemo('demo', AppConfig(), App.settings);
    await pumpEventQueue();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// 科技日报 in the demo: a channel whose posts take comments.
  const channel = -1030;

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(App.settings, Brightness.light),
        home: ChatPage(session: session, chatId: channel),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    // Opened at the first unread post with little after it: the list then moves
    // its newest post down to the bottom bar, on the frame after.
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  /// Brings [finder] into view in the chat's list and taps it.
  Future<void> tapInList(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(finder, 200, scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(finder);
    await settle(tester);
  }

  testWidgets('a post shows its comments; opening them shows the post, the comments, and a place to write', (tester) async {
    await open(tester);
    expect(find.text('发表评论'), findsOneWidget, reason: 'a post nobody has commented on yet');
    final count = find.text('3 条评论');
    await tapInList(tester, count);

    // The comments page: how many, from which channel.
    expect(find.text('3 条评论'), findsOneWidget, reason: 'the title');
    expect(find.descendant(of: find.byType(GlassAppBar), matching: find.text('科技日报')), findsOneWidget);
    expect(find.text('评论区'), findsOneWidget, reason: 'under the post');
    expect(find.textContaining('热重载快了很多', findRichText: true), findsWidgets);
    expect(find.textContaining('Impeller 在老机型上表现怎么样', findRichText: true), findsOneWidget);
    expect(find.textContaining('Flutter 发布新的稳定版', findRichText: true), findsOneWidget, reason: 'the post itself, on top');
    expect(find.text('加入讨论组后才能评论'), findsNothing, reason: 'this group lets anyone comment');
    expect(find.byType(TextField), findsWidgets);

    // A comment of one's own goes into the thread and counts.
    await tester.enterText(find.byType(TextField).last, '期待正式版');
    await settle(tester);
    await tester.tap(find.byIcon(Icons.arrow_upward));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.textContaining('期待正式版', findRichText: true), findsOneWidget);
    expect(find.text('4 条评论'), findsOneWidget, reason: 'the title counts it');

    // And so does the post in the channel.
    await tester.pageBack();
    await settle(tester);
    expect(find.text('4 条评论'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a post without comments opens to an invitation', (tester) async {
    await open(tester);
    await tapInList(tester, find.text('发表评论'));
    expect(find.text('评论'), findsOneWidget, reason: 'the title, with nothing to count');
    expect(find.text('还没有评论，来说两句'), findsOneWidget);
    expect(find.textContaining('苹果公布秋季发布会日期', findRichText: true), findsOneWidget);
    expect(find.textContaining('热重载快了很多', findRichText: true), findsNothing, reason: 'another post’s comments');
    await close(tester);
  });
}
