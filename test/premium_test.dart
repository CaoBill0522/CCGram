// Premium tools: custom emoji in what is sent, the emoji status, boosts, and
// Telegram Business (greeting message, quick replies used in a chat). Without
// Premium each says it needs it.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/custom_emoji.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/dev/demo_emoji.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:ccgram/ui/chat/boost_page.dart';
import 'package:ccgram/ui/chat/sticker_panel.dart';
import 'package:ccgram/ui/home/chat_list.dart';
import 'package:ccgram/ui/settings/business_page.dart';
import 'package:ccgram/ui/settings/emoji_status_page.dart';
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
    dir = Directory.systemTemp.createTempSync('premium');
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

  /// 林晓彤, a private chat.
  const lin = 1002;

  void premium() => session.users.myUser!['is_premium'] = true;

  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> show(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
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

  testWidgets('custom emoji go into the text and out as custom emoji; without Premium they can only be looked at', (tester) async {
    await enterChat(tester, lin);
    await tester.tap(find.byTooltip('表情'));
    await flush(tester);
    final tab = find.descendant(of: find.byType(StickerPanel), matching: find.byIcon(Icons.emoji_emotions_outlined)).first;
    await tester.tap(tab);
    await flush(tester);
    expect(find.text('CCGram 演示表情'), findsOneWidget);
    expect(find.text('发送自定义表情需要 Telegram Premium，可以先看看。'), findsOneWidget);
    final inPanel = find.descendant(of: find.byType(CustomEmojiTab), matching: find.byType(CustomEmoji));
    await tester.tap(inPanel.first);
    await flush(tester);
    expect(find.text('发送自定义表情需要 Telegram Premium'), findsOneWidget);

    premium();
    await tester.tap(find.byTooltip('键盘'));
    await flush(tester);
    await tester.tap(find.byTooltip('表情'));
    await flush(tester);
    await tester.tap(find.descendant(of: find.byType(StickerPanel), matching: find.byIcon(Icons.emoji_emotions_outlined)).first);
    await flush(tester);
    await tester.tap(inPanel.first);
    await flush(tester);
    expect(tester.widget<TextField>(find.byType(TextField).last).controller?.text, '⭐');
    await tester.enterText(find.byType(TextField).last, '⭐ 好');
    await flush(tester);
    await tester.tap(find.byIcon(Icons.arrow_upward));
    await flush(tester);
    final text = session.chats[lin]!.o('last_message')!.o('content')!.o('text')!;
    expect(text.s('text'), '⭐ 好');
    final entity = text.l('entities').firstWhere((e) => e.o('type')?.type == 'textEntityTypeCustomEmoji');
    expect(entity.o('type')!.i('custom_emoji_id'), DemoEmoji.star);
    expect(entity.i('offset'), 0);
    await close(tester);
  });

  testWidgets('the emoji status is picked, for good or for a while', (tester) async {
    premium();
    await show(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(onPressed: () => openEmojiStatusPicker(context, session), child: const Text('go')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await flush(tester);
    expect(find.byType(EmojiStatusPage), findsOneWidget);
    await tester.tap(find.byType(CustomEmoji).first);
    await flush(tester);
    await tester.tap(find.text('一直显示'));
    await flush(tester);
    expect(emojiStatusEmojiId(session.users.myUser!.o('emoji_status')), DemoEmoji.star);
    expect(find.byType(EmojiStatusPage), findsNothing);
    await close(tester);
  });

  testWidgets('boosts: anyone sees the level; boosting needs Premium', (tester) async {
    await show(tester, BoostPage(session: session, chatId: -1030));
    expect(find.text('第 2 级 · 14 次助力'), findsOneWidget);
    await tester.tap(find.text('助力（需要 Premium）'));
    await flush(tester);
    expect(find.text('助力需要 Telegram Premium'), findsOneWidget);

    premium();
    await show(tester, BoostPage(session: session, chatId: -1030));
    await tester.tap(find.widgetWithText(FilledButton, '助力'));
    await flush(tester);
    expect(find.text('第 2 级 · 15 次助力'), findsOneWidget);
    expect(find.text('你已经给这里助力了 1 次'), findsOneWidget);
    await close(tester);
  });

  testWidgets('Business: a greeting message is set up; a quick reply is sent with /name', (tester) async {
    premium();
    await show(tester, BusinessPage(session: session));
    await tester.tap(find.text('问候消息'));
    await flush(tester);
    await tester.tap(find.text('发送问候消息'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '你好！欢迎光临，有什么可以帮你？');
    await tester.tap(find.text('保存'));
    await flush(tester);
    expect(find.byType(AutoMessagePage), findsNothing);
    expect(session.quickReplies.byName('hello'), isNotNull);
    final info = await tester.runAsync(() => session.send('getUserFullInfo', {'user_id': session.users.myId}));
    expect(info!.o('business_info')?.o('greeting_message_settings')?.i('shortcut_id'), session.quickReplies.byName('hello')!.i('id'));
    expect(find.text('开启'), findsOneWidget);

    await tester.tap(find.text('快捷回复'));
    await flush(tester);
    expect(find.text('/thanks'), findsOneWidget);
    expect(find.text('/hello'), findsNothing, reason: 'the greeting is kept apart');
    await close(tester);

    await enterChat(tester, lin);
    await tester.enterText(find.byType(TextField).last, '/th');
    await flush(tester);
    await tester.tap(find.text('/thanks'));
    await flush(tester);
    expect(session.chats[lin]!.o('last_message')!.at(['content', 'text', 'text']), '谢谢！收到了，我稍后回复你。');
    await close(tester);
  });
}
