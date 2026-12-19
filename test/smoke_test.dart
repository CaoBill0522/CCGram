// A walk through what a user reaches from CCGram 特性, and through every demo
// chat in each look 个性化 offers: nothing may throw or overflow on the way.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/core/stores.dart';
import 'package:ccgram/ui/chat/chat_page.dart';
import 'package:ccgram/ui/chat/message_bubble.dart';
import 'package:ccgram/ui/settings/account_wipe_page.dart';
import 'package:ccgram/ui/settings/ccgram_features_page.dart';
import 'package:ccgram/ui/widgets/grouped.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('smoke');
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

  /// A phone-sized screen.
  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  Widget app(Widget home, {Brightness brightness = Brightness.light}) => ListenableBuilder(
    listenable: App.settings,
    builder: (context, _) => MaterialApp(theme: buildTheme(App.settings, brightness), home: home),
  );

  /// Taps every switch on the page in view and back, scrolling down as it goes.
  Future<void> flipSwitches(WidgetTester tester) async {
    final seen = <String>{};
    for (var round = 0; round < 6; round++) {
      for (final element in find.byType(Switch).evaluate().toList()) {
        final row = find.ancestor(of: find.byWidget(element.widget), matching: find.byType(InkWell)).first;
        final key = '${tester.getTopLeft(row)}';
        if (!seen.add(key)) continue;
        await tester.tap(find.byWidget(element.widget), warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      await tester.drag(find.byType(ListView).first, const Offset(0, -500));
      await tester.pumpAndSettle();
    }
  }

  testWidgets('every page under CCGram 特性 opens, and its settings can be changed and reset', (tester) async {
    phone(tester);
    await tester.pumpWidget(app(CCGramFeaturesPage(session: session)));
    await tester.pumpAndSettle();
    for (final row in ['主题与图标', '头像与列表', '聊天界面', '关键词', '折叠频道推广帖', '语音转文字', 'AI']) {
      await tester.scrollUntilVisible(find.text(row), 200, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text(row));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: row);
      expect(find.byType(BackButton).evaluate().isNotEmpty || find.byType(Scaffold).evaluate().length > 1, isTrue, reason: '$row opened');
      if (const {'主题与图标', '头像与列表', '聊天界面'}.contains(row)) {
        await flipSwitches(tester);
        await tester.scrollUntilVisible(find.text('恢复默认').first, 300, scrollable: find.byType(Scrollable).first);
        await tester.tap(find.text('恢复默认').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('恢复默认').last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$row reset');
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    // What 恢复默认 put back.
    final s = App.settings;
    expect([s.pureBlack, s.compactList, s.avatarsBeside, s.bubbleTail, s.readAsText, s.nameOutside], everyElement(isFalse));
    expect([s.metaPlace, s.replyQuote], [0, 0]);
    expect([s.roundAvatars, s.badgeIncludesMuted, s.tabLabels, s.contactsTab, s.discoverTab, s.colorfulNames], everyElement(isTrue));
  });

  testWidgets('清空账号 is a row of 账号工具; its page has the button, which warns before anything is done', (tester) async {
    phone(tester);
    await tester.pumpWidget(app(CCGramFeaturesPage(session: session)));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('清空账号'), 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('清空账号'));
    await tester.pumpAndSettle();
    expect(find.text('清空账号'), findsOneWidget);
    // In the same card as the other tools, not a button of its own below them.
    final group = find.ancestor(of: find.text('清空账号'), matching: find.byType(SettingsGroup));
    expect(find.descendant(of: group, matching: find.text('一键清空黑名单')), findsOneWidget);

    await tester.tap(find.text('清空账号'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountWipeStartPage), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing, reason: 'nothing is asked until the button is pressed');

    await tester.tap(find.descendant(of: find.byType(SettingsRow), matching: find.text('清空账号')).last);
    await tester.pumpAndSettle();
    expect(find.text('清空账号？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountWipeStartPage), findsOneWidget);
    expect(find.byType(AccountWipePage), findsNothing);
  });

  for (final brightness in Brightness.values) {
    for (final (beside, tail, round, place, quote, words, nameOut) in [
      (false, false, false, 0, 0, false, false),
      (true, true, true, 1, 2, true, true),
      (false, true, false, 2, 1, true, true),
      (true, false, false, 2, 2, false, false),
    ]) {
      testWidgets('every demo chat opens: ${brightness.name}, avatars beside $beside, tails $tail, round $round, time $place, quote $quote, '
          'read as words $words, names outside $nameOut', (tester) async {
        phone(tester);
        App.settings
          ..avatarsBeside = beside
          ..bubbleTail = tail
          ..roundAvatars = round
          ..metaPlace = place
          ..replyQuote = quote
          ..readAsText = words
          ..nameOutside = nameOut
          ..outgoingBubble = tail ? const Color(0xFF2AABEE) : null;
        final chats = [...session.chats.chats.keys];
        expect(chats, isNotEmpty);
        var bubbles = 0;
        for (final chatId in chats) {
          await tester.pumpWidget(
            app(
              ChatPage(session: session, chatId: chatId),
              brightness: brightness,
            ),
          );
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump(const Duration(milliseconds: 500));
          expect(tester.takeException(), isNull, reason: 'chat $chatId');
          bubbles += find.byType(MessageBubble).evaluate().length;
          await tester.pumpWidget(const SizedBox());
          // Whatever the chat left running finishes without touching it.
          await tester.pump(const Duration(seconds: 30));
          expect(tester.takeException(), isNull, reason: 'after leaving chat $chatId');
        }
        expect(bubbles, greaterThan(chats.length), reason: 'the chats had messages to draw');
      });
    }
  }

  test('the 消息 badge can leave muted chats out', () {
    final all = session.chats.unreadChats(const ChatListKey.main());
    final unmuted = session.chats.unreadChats(const ChatListKey.main(), includeMuted: false);
    expect(unmuted, lessThanOrEqualTo(all));
  });
}
