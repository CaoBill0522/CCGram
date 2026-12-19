// Settings and details added after the big batch: privacy and archive
// settings, personal channel, data usage, logging in a computer by QR code,
// who read a message, quote replies, gifts, similar channels and shared folders.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/core/stores.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:ccgram/ui/chat/chat_info_page.dart';
import 'package:ccgram/ui/chat/message_bubble.dart';
import 'package:ccgram/ui/chat/profile_extras.dart';
import 'package:ccgram/ui/home/chat_list.dart';
import 'package:ccgram/ui/home/folder_links.dart';
import 'package:ccgram/ui/home/folder_pages.dart';
import 'package:ccgram/ui/settings/account_page.dart';
import 'package:ccgram/ui/settings/devices_page.dart';
import 'package:ccgram/ui/settings/privacy_page.dart';
import 'package:ccgram/ui/settings/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('more');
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

  /// The chat's list of messages, older ones further up.
  final messageList = find.ancestor(of: find.byType(MessageBubble).first, matching: find.byType(Scrollable)).first;

  Future<Json> get(WidgetTester tester, String method) async => (await tester.runAsync(() => session.send(method)))!;

  testWidgets('privacy: read time, who may start chats, auto-delete for new chats, archive', (tester) async {
    await show(tester, PrivacyPage(session: session));
    await tester.scrollUntilVisible(find.text('显示已读时间'), 300);
    await tester.tap(find.descendant(of: find.widgetWithText(Row, '显示已读时间'), matching: find.byType(Switch)));
    await flush(tester);
    expect((await get(tester, 'getReadDatePrivacySettings')).b('show_read_date'), isFalse);

    await tester.tap(find.text('谁能给我发新消息'));
    await flush(tester);
    await tester.tap(find.text('只有联系人和 Premium 用户'));
    await flush(tester);
    expect(find.text('这项设置需要 Telegram Premium'), findsOneWidget);

    await tester.tap(find.text('新聊天自动删除消息'));
    await flush(tester);
    await tester.tap(find.text('1 周'));
    await flush(tester);
    expect((await get(tester, 'getDefaultMessageAutoDeleteTime')).i('time'), 7 * 86400);

    await tester.scrollUntilVisible(find.text('文件夹里的聊天也留在归档'), 300);
    await tester.tap(find.descendant(of: find.widgetWithText(Row, '文件夹里的聊天也留在归档'), matching: find.byType(Switch)));
    await flush(tester);
    expect((await get(tester, 'getArchiveChatListSettings')).b('keep_chats_from_folders_archived'), isTrue);
    expect(find.text('生日'), findsOneWidget, reason: 'who sees the birthday');
    await close(tester);
  });

  testWidgets('the personal channel, and the gifts received: hidden, or turned into Stars', (tester) async {
    await show(tester, AccountPage(session: session));
    await tester.scrollUntilVisible(find.text('个人频道'), 300);
    await tester.tap(find.text('个人频道'));
    await flush(tester);
    await tester.tap(find.text('每日一图').last);
    await flush(tester);
    expect(find.text('每日一图'), findsOneWidget, reason: 'shown as the personal channel');

    await tester.tap(find.text('我收到的礼物'));
    await flush(tester);
    expect(find.byType(ReceivedGiftsPage), findsOneWidget);
    await tester.tap(find.text('林 晓彤'));
    await flush(tester);
    expect(find.text('谢谢你帮我搬家 🙏'), findsOneWidget);
    await tester.tap(find.text('换成 20 颗星星'));
    await flush(tester);
    await tester.tap(find.text('换成星星'));
    await flush(tester);
    expect(find.text('还没有礼物'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a profile shows the birthday (today!), the personal channel and gifts; a channel its look-alikes', (tester) async {
    await show(tester, ChatInfoPage(session: session, chatId: 1002));
    expect(find.textContaining('今天生日'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('礼物（2）'), 300);
    await tester.tap(find.text('礼物（2）'));
    await flush(tester);
    expect(find.text('换成 20 颗星星'), findsNothing, reason: 'not one’s own');
    await close(tester);

    await show(tester, ChatInfoPage(session: session, chatId: 1003));
    expect(find.text('个人频道'), findsOneWidget, reason: 'Alex’s channel');
    await close(tester);

    await show(tester, ChatInfoPage(session: session, chatId: -1030));
    await tester.scrollUntilVisible(find.text('相似频道'), 300);
    await tester.tap(find.text('相似频道'));
    await flush(tester);
    expect(find.byType(SimilarChannelsPage), findsOneWidget);
    expect(find.text('每日一图'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a computer logs in by its QR code, once confirmed; a device can stop taking calls', (tester) async {
    DevicesPage.scanOverride = () async => 'tg://login?token=AbCdEf';
    addTearDown(() => DevicesPage.scanOverride = null);
    await show(tester, DevicesPage(session: session));
    await tester.tap(find.text('扫码登录电脑版'));
    await flush(tester);
    expect(find.text('在这台设备上登录你的账号？'), findsOneWidget);
    await tester.tap(find.text('登录'));
    await flush(tester);
    expect(find.textContaining('已在'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('Telegram Desktop'), 300);
    await tester.tap(find.textContaining('Telegram Desktop').first);
    await flush(tester);
    await tester.tap(find.text('在这台设备上接听来电'));
    await flush(tester);
    final sessions = await tester.runAsync(() => session.send('getActiveSessions'));
    expect(sessions!.l('sessions').firstWhere((s) => s.s('application_name') == 'Telegram Desktop').b('can_accept_calls'), isFalse);

    DevicesPage.scanOverride = () async => 'https://example.com';
    await close(tester);
    await show(tester, DevicesPage(session: session));
    await tester.tap(find.text('扫码登录电脑版'));
    await flush(tester);
    expect(find.text('这不是 Telegram 登录二维码'), findsOneWidget);
    await close(tester);
  });

  testWidgets('when it was read, who read it, and a reply quoting part of it', (tester) async {
    await enterChat(tester, 1002);
    await tester.scrollUntilVisible(find.textContaining('好的，那就这么定了', findRichText: true), 300, scrollable: messageList);
    await tester.longPress(find.textContaining('好的，那就这么定了', findRichText: true));
    await flush(tester);
    await tester.tap(find.text('已读时间'));
    await flush(tester);
    expect(find.textContaining('已读于'), findsOneWidget);
    // The note goes away before the next hold.
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 1));
    await tester.scrollUntilVisible(find.textContaining('好的，那就这么定了', findRichText: true), -300, scrollable: messageList);
    // The list runs on under the floating input bar: bring the message up clear of it.
    await tester.drag(messageList, const Offset(0, -150));
    await flush(tester);
    await tester.longPress(find.textContaining('好的，那就这么定了', findRichText: true));
    await flush(tester);
    await tester.tap(find.text('引用回复'));
    await flush(tester);
    await tester.tap(find.text('引用全部'));
    await flush(tester);
    expect(find.text('「好的，那就这么定了 👌」'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '收到');
    await flush(tester);
    await tester.tap(find.byIcon(Icons.arrow_upward));
    await flush(tester);
    // The demo's other side may have answered since: look the reply up.
    final history = await tester.runAsync(
      () => session.send('getChatHistory', {'chat_id': 1002, 'from_message_id': 0, 'offset': 0, 'limit': 10, 'only_local': false}),
    );
    final sent = history!.l('messages').firstWhere((m) => m.at(['content', 'text', 'text']) == '收到');
    expect(sent.o('reply_to')?.o('quote')?.o('text')?.s('text'), '好的，那就这么定了 👌');
    await close(tester);

    await enterChat(tester, -20);
    await tester.scrollUntilVisible(find.textContaining('太好了，我带水果和能量棒', findRichText: true), 300, scrollable: messageList);
    // Out from under the pinned message at the top.
    await tester.drag(messageList, const Offset(0, 250));
    await flush(tester);
    await tester.longPress(find.textContaining('太好了，我带水果和能量棒', findRichText: true));
    await flush(tester);
    await tester.tap(find.text('谁读过'));
    await flush(tester);
    expect(find.text('3 人读过'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a folder is shared by link; a shared folder is added from one', (tester) async {
    await show(tester, FolderEditPage(session: session, folderId: 1));
    await tester.scrollUntilVisible(find.text('分享文件夹'), 300, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('分享文件夹'));
    await flush(tester);
    await tester.tap(find.text('创建链接'));
    await flush(tester);
    expect(find.text('t.me/addlist/demo1'), findsOneWidget);
    await close(tester);

    await show(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(onPressed: () => openFolderInviteLink(context, session, 'https://t.me/addlist/abc'), child: const Text('link')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('link'));
    await flush(tester);
    expect(find.text('添加文件夹「Flutter 圈」'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '添加文件夹'));
    await flush(tester);
    final folders = session.chats.folders.map((f) => f.o('name')?.o('text')?.s('text')).toList();
    expect(folders, contains('Flutter 圈'));
    await close(tester);
  });

  testWidgets('data usage, by network and kind, and reset', (tester) async {
    await show(tester, NetworkUsagePage(session: session));
    expect(find.text('Wi-Fi'), findsOneWidget);
    expect(find.text('移动数据'), findsOneWidget);
    expect(find.text('通话'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('清零'), 300);
    await tester.tap(find.text('清零').last);
    await flush(tester);
    await tester.tap(find.text('清零').last);
    await flush(tester);
    expect(find.text('还没有网络用量'), findsOneWidget);
    await close(tester);
  });

  test('chats pin up to the list\'s limit, and the one past it is refused in words', () async {
    const main = ChatListKey.main();
    Future<void> pin(int id, bool on) => session.send('toggleChatIsPinned', {'chat_list': main.toJson(), 'chat_id': id, 'is_pinned': on});
    final first = session.chats.ordered(main).first; // The demo starts with one pinned chat.
    final others = session.chats.ordered(main).skip(1).take(5).toList();
    for (final id in others.take(4)) {
      await pin(id, true);
    }
    await pumpEventQueue();
    expect(session.chats.ordered(main).take(5).toSet(), {first, ...others.take(4)});

    Object? refused;
    try {
      await pin(others.last, true);
    } catch (e) {
      refused = e;
    }
    expect(describeError(refused!), '置顶的对话已达上限，请先取消置顶一个再试');

    await pin(first, false);
    await pin(others.last, true);
    await pumpEventQueue();
    expect(session.chats.ordered(main).take(5).toSet(), {...others});
  });
}
