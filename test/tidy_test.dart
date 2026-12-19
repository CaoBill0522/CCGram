// CCGram 净化: each switch puts one part of Telegram out of sight (the
// stories, the emoji next to names, message effects, voice chats, gifts…),
// and turning it back on brings it back.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/pull_haptics.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/ui/call/group_call_page.dart';
import 'package:ccgram/ui/chat/chat_info_page.dart';
import 'package:ccgram/ui/chat/chat_theme.dart';
import 'package:ccgram/ui/chat/message_effects.dart';
import 'package:ccgram/ui/home/chat_list.dart';
import 'package:ccgram/ui/home/home_page.dart';
import 'package:ccgram/ui/settings/account_page.dart';
import 'package:ccgram/ui/settings/ccgram_features_page.dart';
import 'package:ccgram/ui/stories/stories_bar.dart';
import 'package:ccgram/ui/widgets/custom_emoji.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('tidy');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    PullHaptics.override = (_, _) {};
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

  /// Alex Chen: a theme set for the chat, and a last message sent with 🎉.
  const alex = 1003;

  /// Flutter 中文交流群, with a voice chat going on.
  const group = -1031;

  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// [height]: tall enough for a whole page to be built, where what is looked
  /// for is something that must not be there.
  Future<void> show(WidgetTester tester, Widget page, {double height = 874}) async {
    tester.view.physicalSize = Size(402 * 3, height * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(App.settings, Brightness.light), home: page));
    await flush(tester);
  }

  Future<void> enterChat(WidgetTester tester, int chatId) async {
    await show(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(onPressed: () => openChat(context, session, chatId), child: const Text('open')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await flush(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  /// What the input bar's panel offers.
  Finder inPanel(String label) => find.descendant(of: find.byType(GridView), matching: find.text(label, skipOffstage: false), skipOffstage: false);

  testWidgets('the page: everything shown at first; one switch, all off (asked first), all back on', (tester) async {
    await show(tester, CCGramFeaturesPage(session: session), height: 1800);
    expect(find.text('CCGram 净化'), findsOneWidget);
    expect(find.text('全部显示'), findsOneWidget);
    await tester.tap(find.text('CCGram 净化'));
    await flush(tester);

    final switches = find.byType(Switch);
    expect(switches, findsNWidgets(Tidied.values.length));
    expect(tester.widgetList<Switch>(switches).every((s) => s.value), isTrue);
    expect(find.text('全部打开'), findsNothing, reason: 'nothing to turn back on');

    await tester.tap(find.text('快拍'));
    await flush(tester);
    expect(App.settings.shows(Tidied.stories), isFalse);
    expect(App.settings.tidiedAway, 1);
    expect(tester.widgetList<Switch>(switches).where((s) => !s.value), hasLength(1));

    await tester.tap(find.text('全部关闭'));
    await flush(tester);
    expect(find.text('关闭这里的全部功能？'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '全部关闭'));
    await flush(tester);
    expect(Tidied.values.every((p) => !App.settings.shows(p)), isTrue);
    expect(find.text('全部关闭'), findsNothing);

    await tester.tap(find.text('全部打开'));
    await flush(tester);
    expect(App.settings.tidiedAway, 0);

    // The row leading here says how much is put away.
    App.settings.setShown(Tidied.gifts, false);
    App.settings.setShown(Tidied.dice, false);
    await tester.pageBack();
    await flush(tester);
    expect(find.text('已关闭 2 项'), findsOneWidget);
    await close(tester);
  });

  testWidgets('the stories: off, pulling and holding brings nothing out; off while out, they go', (tester) async {
    final list = find.byType(ListView).first;
    Future<void> pullAndHold() async {
      final gesture = await tester.startGesture(tester.getCenter(list));
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(0, 40));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 300));
      await gesture.up();
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await show(tester, ChatsTab(session: session));
    await pullAndHold();
    expect(find.byType(StoriesBar), findsOneWidget);

    App.settings.setShown(Tidied.stories, false);
    await flush(tester);
    expect(find.byType(StoriesBar), findsNothing, reason: 'gone at once');
    await pullAndHold();
    expect(find.byType(StoriesBar), findsNothing);
    expect(find.text('林 晓彤'), findsWidgets, reason: 'the chats are all still there');

    App.settings.setShown(Tidied.stories, true);
    await flush(tester);
    await pullAndHold();
    expect(find.byType(StoriesBar), findsOneWidget);
    await close(tester);
  });

  testWidgets('the emoji next to names goes from the chat list as it is, and from one’s own profile settings', (tester) async {
    final status = find.descendant(of: find.byType(EmojiStatusBadge), matching: find.byType(CustomEmoji));
    await show(tester, ChatsTab(session: session));
    expect(status, findsWidgets);

    App.settings.setShown(Tidied.emojiStatus, false);
    await flush(tester);
    expect(status, findsNothing);
    await close(tester);

    await show(tester, AccountPage(session: session), height: 1800);
    expect(find.text('姓名'), findsOneWidget);
    expect(find.text('表情状态'), findsNothing);
    expect(find.text('我收到的礼物'), findsOneWidget, reason: 'gifts are still on');
    await close(tester);
  });

  testWidgets('search without suggestions: nothing before typing', (tester) async {
    await show(tester, SearchPage(session: session));
    expect(find.text('常用联系人'), findsOneWidget);
    await close(tester);

    App.settings.setShown(Tidied.searchSuggestions, false);
    await show(tester, SearchPage(session: session));
    expect(find.text('常用联系人'), findsNothing);
    expect(find.text('最近打开'), findsNothing);
    expect(find.text('输入关键词开始搜索'), findsOneWidget);
    await close(tester);
  });

  testWidgets('in a chat: no effect played, marked or offered; the chat’s theme left aside; no dice, gifts or apps in the panel', (tester) async {
    await enterChat(tester, alex);
    expect(find.byType(EffectBadge), findsOneWidget);
    expect(find.byType(ChatThemeBackground), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.tap(find.byTooltip('更多'));
    await flush(tester);
    for (final label in ['骰子', '礼物', '咖啡小馆', '文件']) {
      expect(inPanel(label), findsOneWidget, reason: label);
    }
    await close(tester);

    for (final part in [Tidied.effects, Tidied.chatThemes, Tidied.dice, Tidied.gifts, Tidied.attachApps]) {
      App.settings.setShown(part, false);
    }
    await enterChat(tester, alex);
    expect(find.byType(EffectBadge), findsNothing);
    expect(find.text('🎉'), findsNothing);
    expect(find.byWidgetPredicate((w) => w.runtimeType.toString() == '_PlayOnce'), findsNothing, reason: 'nothing plays');
    expect(find.byType(ChatThemeBackground), findsNothing);

    await tester.enterText(find.byType(TextField).last, 'hi');
    await flush(tester);
    await tester.longPress(find.byIcon(Icons.arrow_upward));
    await flush(tester);
    expect(find.text('带特效发送'), findsNothing);
    await tester.tapAt(const Offset(200, 80));
    await flush(tester);
    await tester.enterText(find.byType(TextField).last, '');
    await flush(tester);

    await tester.tap(find.byTooltip('更多'));
    await flush(tester);
    for (final label in ['骰子', '礼物', '咖啡小馆']) {
      expect(inPanel(label), findsNothing, reason: label);
    }
    expect(inPanel('文件'), findsOneWidget);

    // Back on, the theme is drawn again without leaving the chat.
    App.settings.setShown(Tidied.chatThemes, true);
    await flush(tester);
    expect(find.byType(ChatThemeBackground), findsOneWidget);
    await close(tester);
  });

  testWidgets('a group’s voice chat: no banner, and none in the panel', (tester) async {
    await enterChat(tester, group);
    expect(find.byType(VideoChatBanner), findsOneWidget);
    await tester.tap(find.byTooltip('更多'));
    await flush(tester);
    expect(inPanel('语音聊天'), findsOneWidget);
    await close(tester);

    App.settings.setShown(Tidied.voiceChats, false);
    await enterChat(tester, group);
    expect(find.byType(VideoChatBanner), findsNothing);
    await tester.tap(find.byTooltip('更多'));
    await flush(tester);
    expect(inPanel('语音聊天'), findsNothing);
    expect(inPanel('文件'), findsOneWidget);
    await close(tester);
  });

  testWidgets('profiles: gifts, the chat theme, boosts and similar channels', (tester) async {
    await show(tester, ChatInfoPage(session: session, chatId: 1002), height: 2400);
    for (final label in ['送礼物', '礼物（2）', '聊天主题']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await close(tester);
    await show(tester, ChatInfoPage(session: session, chatId: -1030), height: 2400);
    expect(find.text('相似频道'), findsOneWidget);
    expect(find.text('助力'), findsOneWidget);
    await close(tester);

    App.settings.setAllShown(false);
    await show(tester, ChatInfoPage(session: session, chatId: 1002), height: 2400);
    expect(find.textContaining('生日'), findsWidgets, reason: 'the rest of the profile is there');
    for (final label in ['送礼物', '礼物（2）', '聊天主题']) {
      expect(find.text(label), findsNothing, reason: label);
    }
    await close(tester);
    await show(tester, ChatInfoPage(session: session, chatId: -1030), height: 2400);
    expect(find.text('相似频道'), findsNothing);
    expect(find.text('助力'), findsNothing);
    await close(tester);
    await show(tester, AccountPage(session: session), height: 1800);
    expect(find.text('我收到的礼物'), findsNothing);
    await close(tester);
  });
}
