// What the official apps do that CCGram now does too: sending a poll, a
// contact, a location or a die; scheduled messages; every reaction and paid
// (Stars) ones; inline bots and bot commands; Telegram's translation; folders;
// join requests, invite links and the admin log; archived sticker sets; gifts.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/format.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:ccgram/ui/chat/admin_pages.dart';
import 'package:ccgram/ui/chat/attach_pages.dart';
import 'package:ccgram/ui/chat/chat_page.dart';
import 'package:ccgram/ui/chat/group_manage.dart';
import 'package:ccgram/ui/chat/message_bubble.dart';
import 'package:ccgram/ui/chat/message_menu.dart';
import 'package:ccgram/ui/chat/scheduled.dart';
import 'package:ccgram/ui/chat/stars.dart';
import 'package:ccgram/ui/chat/sticker_sets.dart';
import 'package:ccgram/ui/home/folder_pages.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('features');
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

  /// In the demo: 林晓彤, 科技日报 (a channel that takes Stars), RSS Bot, and
  /// a group the user is an admin of, with people asking to join.
  const friend = 1002, channel = -1030, bot = 1005, group = -1031;

  Future<void> show(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(App.settings, Brightness.light), home: page));
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> open(WidgetTester tester, int chatId) => show(tester, ChatPage(session: session, chatId: chatId));

  /// Lets requests answer, including those that leave the test's fake clock
  /// (formatting text goes through TDLib itself).
  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// Waits (up to a few seconds) for [done].
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 60 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  /// The user's own messages of [type] in the chat on screen.
  List<Json> sent(WidgetTester tester, String type) => [
    for (final b in tester.widgetList<MessageBubble>(find.byType(MessageBubble)))
      if (b.message.o('content')?.type == type && b.message.b('is_outgoing')) b.message,
  ];

  /// Opens the input bar's "more" panel and taps [label] in it.
  Future<void> more(WidgetTester tester, String label) async {
    await tester.tap(find.byTooltip('更多'));
    await flush(tester);
    final item = find.descendant(of: find.byType(GridView), matching: find.text(label));
    await tester.scrollUntilVisible(
      item,
      60,
      scrollable: find.descendant(of: find.byType(GridView), matching: find.byType(Scrollable)),
    );
    await tester.tap(item);
    await flush(tester);
  }

  /// A text message fully on screen.
  Finder textMessage(WidgetTester tester) {
    for (final b in tester.widgetList<MessageBubble>(find.byType(MessageBubble))) {
      if (b.message.o('content')?.type != 'messageText' || b.album != null || b.message.o('sending_state') != null) continue;
      final lift = find.descendant(of: find.byWidget(b), matching: find.byType(PressLift));
      if (lift.evaluate().isEmpty) continue;
      final rect = tester.getRect(lift);
      if (rect.top > 120 && rect.bottom < 650) return lift;
    }
    throw StateError('no text message on screen');
  }

  Finder field() => find.byType(TextField).last;

  testWidgets('a poll, a contact, a location and a die go out from the more panel', (tester) async {
    await open(tester, friend);

    await more(tester, '投票');
    final poll = find.byType(PollComposerPage);
    expect(poll, findsOneWidget);
    final fields = find.descendant(of: poll, matching: find.byType(TextField));
    await tester.enterText(fields.at(0), '周六去哪儿？');
    await tester.enterText(fields.at(1), '香山');
    await tester.enterText(fields.at(2), '八达岭');
    await tester.pump();
    await tester.tap(find.text('发送'));
    await flush(tester);
    final polls = sent(tester, 'messagePoll');
    expect(polls.last.o('content')!.o('poll')!.o('question')!.s('text'), '周六去哪儿？');
    // Voting shows the results.
    await tester.tap(find.text('香山'));
    await flush(tester);
    expect(find.text('100%'), findsOneWidget);

    await more(tester, '联系人');
    await tester.tap(find.text('我的联系方式'));
    await flush(tester);
    expect(sent(tester, 'messageContact').single.o('content')!.o('contact')!.s('phone_number'), '8613800000000');

    await more(tester, '位置');
    await tester.tap(find.text('发送我的当前位置'));
    await flush(tester);
    expect(sent(tester, 'messageLocation').single.o('content')!.o('location')!.d('latitude'), closeTo(31.23, 0.01));

    await more(tester, '骰子');
    await tester.tap(find.text('🎲'));
    await flush(tester);
    expect(sent(tester, 'messageDice').single.o('content')!.s('emoji'), '🎲');
    await close(tester);
  });

  testWidgets('a message scheduled for later waits in its list, and goes out from there', (tester) async {
    await open(tester, friend);
    await tester.enterText(field(), '晚点再发的话');
    await flush(tester);
    await tester.longPress(find.byIcon(Icons.arrow_upward));
    await flush(tester);
    expect(find.text('静默发送'), findsOneWidget);
    expect(find.text('对方上线时发送'), findsOneWidget, reason: 'she shows when she was last online');
    await tester.tap(find.text('定时发送'));
    await flush(tester);
    await tester.tap(find.descendant(of: find.byType(BottomSheet), matching: find.byType(FilledButton)));
    await flush(tester);
    expect(find.textContaining('已定时'), findsOneWidget);
    expect(sent(tester, 'messageText').where((m) => contentText(m.o('content')) == '晚点再发的话'), isEmpty, reason: 'not in the chat yet');

    await tester.tap(find.byTooltip('定时消息'));
    await flush(tester);
    expect(find.byType(ScheduledMessagesPage), findsOneWidget);
    expect(find.textContaining('将于'), findsOneWidget);
    await tester.tap(find.text('晚点再发的话'));
    await flush(tester);
    await tester.tap(find.text('立即发送'));
    await flush(tester);
    expect(find.text('没有定时消息'), findsOneWidget);
    await tester.pageBack();
    await flush(tester);
    expect(sent(tester, 'messageText').where((m) => contentText(m.o('content')) == '晚点再发的话'), hasLength(1));
    expect(find.byTooltip('定时消息'), findsNothing, reason: 'none left');
    await close(tester);
  });

  testWidgets('every reaction is a tap away, and a channel takes Stars', (tester) async {
    await open(tester, friend);
    await tester.longPress(textMessage(tester));
    await flush(tester);
    await tester.tap(find.byIcon(Icons.expand_more_rounded));
    await flush(tester);
    await tester.tap(find.text('🦄'));
    await flush(tester);
    expect(find.text('🦄'), findsOneWidget, reason: 'under the message');

    await tester.pumpWidget(const SizedBox());
    await open(tester, channel);
    await tester.longPress(textMessage(tester));
    await flush(tester);
    await tester.tap(find.text('⭐'));
    await flush(tester);
    expect(find.text('送星星'), findsOneWidget);
    await tester.tap(find.text('⭐ 5'));
    await tester.pump();
    await tester.tap(find.text('送出 5 颗星星'));
    await flush(tester);
    final paid = [
      for (final b in tester.widgetList<MessageBubble>(find.byType(MessageBubble)))
        for (final r in b.message.o('interaction_info')?.o('reactions')?.l('reactions') ?? const <Json>[])
          if (r.o('type')?.type == 'reactionTypePaid') r,
    ];
    expect(paid.single.i('total_count'), 5);
    expect(await tester.runAsync(() => starBalance(session)), 115);
    await close(tester);
  });

  testWidgets('an inline bot answers from the input, and a bot’s commands are a menu', (tester) async {
    await open(tester, friend);
    await tester.enterText(field(), '@gif cat');
    await tester.pump(const Duration(milliseconds: 400));
    await flush(tester);
    final result = find.byKey(const ValueKey(('inline', 'g0')));
    expect(result, findsOneWidget);
    await tester.tap(result);
    await flush(tester);
    expect(sent(tester, 'messageAnimation'), hasLength(1));
    expect(tester.widget<TextField>(field()).controller!.text, isEmpty);

    await tester.pumpWidget(const SizedBox());
    await open(tester, bot);
    await flush(tester);
    await tester.tap(find.byTooltip('机器人命令'));
    await flush(tester);
    await tester.tap(find.text('/help'));
    await until(tester, () => sent(tester, 'messageText').isNotEmpty);
    expect(sent(tester, 'messageText').map((m) => contentText(m.o('content'))), contains('/help'));

    // Typing "/" offers them too.
    await tester.enterText(field(), '/su');
    await flush(tester);
    expect(find.text('/subscribe'), findsOneWidget);
    await close(tester);
  });

  testWidgets('Telegram translates a message into the app’s language', (tester) async {
    await open(tester, friend);
    await tester.longPress(textMessage(tester));
    await flush(tester);
    await tester.tap(find.text('翻译'));
    await flush(tester);
    expect(find.textContaining('[zh-Hans]', findRichText: true), findsOneWidget);
    await close(tester);
  });

  testWidgets('folders are made, and Telegram’s suggestions added', (tester) async {
    await show(tester, ChatFoldersPage(session: session));
    await flush(tester);
    await tester.tap(find.text('新建文件夹'));
    await flush(tester);
    await tester.enterText(find.byType(TextField), '同事');
    await tester.tap(find.text('群组'));
    await tester.pump();
    await tester.tap(find.text('完成'));
    await flush(tester);
    expect(session.chats.folders.map(folderName), contains('同事'));
    expect(find.text('同事'), findsOneWidget, reason: 'listed with the others');

    await tester.tap(find.text('添加'));
    await flush(tester);
    expect(session.chats.folders.map(folderName), contains('未读'));
    await close(tester);
  });

  testWidgets('an admin sees join requests, makes invite links, and reads the log', (tester) async {
    await show(tester, EditChatPage(session: session, chatId: group, description: ''));
    await flush(tester);
    expect(find.text('入群申请'), findsOneWidget);
    expect(find.text('2'), findsOneWidget, reason: 'two waiting');
    await tester.tap(find.text('入群申请'));
    await flush(tester);
    expect(find.byType(JoinRequestsPage), findsOneWidget);
    await tester.tap(find.text('同意').first);
    await flush(tester);
    expect(find.text('同意'), findsOneWidget, reason: 'one left');
    await tester.pageBack();
    await flush(tester);

    await tester.tap(find.text('管理邀请链接'));
    await flush(tester);
    expect(find.text('线下活动'), findsOneWidget);
    await tester.tap(find.text('新建邀请链接'));
    await flush(tester);
    await tester.enterText(find.byType(TextField), '内测');
    await tester.tap(find.text('需要管理员审核'));
    await tester.pump();
    await tester.tap(find.text('创建'));
    await flush(tester);
    expect(find.text('内测'), findsOneWidget);
    expect(find.textContaining('需要审核'), findsOneWidget);
    await tester.pageBack();
    await flush(tester);

    await tester.tap(find.text('操作日志'));
    await flush(tester);
    expect(find.textContaining('把慢速模式设为每 30 秒一条', findRichText: true), findsOneWidget);
    expect(find.textContaining('通过邀请链接加入了', findRichText: true), findsOneWidget);
    await close(tester);
  });

  testWidgets('a sticker set put away comes back from the archive', (tester) async {
    await show(tester, StickerSearchPage(session: session));
    await flush(tester);
    expect(find.text('已归档的贴纸包'), findsNothing);
    await tester.longPress(find.text('徒步小熊'));
    await flush(tester);
    await tester.tap(find.text('归档「徒步小熊」'));
    await flush(tester);
    await tester.tap(find.text('已归档的贴纸包'));
    await flush(tester);
    expect(find.text('徒步小熊'), findsOneWidget);
    await tester.tap(find.text('添加'));
    await flush(tester);
    expect(find.text('没有归档的贴纸包'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a gift is sent for Stars', (tester) async {
    await show(tester, GiftPickerPage(session: session, userId: 2));
    await flush(tester);
    expect(find.text('已售罄'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey(('gift', 503))));
    await flush(tester);
    expect(find.text('送给 林 晓彤'), findsOneWidget);
    await tester.tap(find.text('用 25 颗星星送出'));
    await flush(tester);
    expect(await tester.runAsync(() => starBalance(session)), 95);
    await close(tester);
  });
}
