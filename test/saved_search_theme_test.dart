// Saved Messages by source, auto-download on mobile data and Wi-Fi, chat
// themes both sides see, and the search page before anything is typed.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/auto_download.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:ccgram/ui/chat/chat_info_page.dart';
import 'package:ccgram/ui/chat/chat_page.dart';
import 'package:ccgram/ui/chat/chat_theme.dart';
import 'package:ccgram/ui/chat/message_bubble.dart';
import 'package:ccgram/ui/chat/message_content.dart';
import 'package:ccgram/ui/chat/saved_messages_page.dart';
import 'package:ccgram/ui/home/chat_list.dart';
import 'package:ccgram/ui/home/home_page.dart';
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
    dir = Directory.systemTemp.createTempSync('round3');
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
  tearDown(() {
    AutoDownload.instance.debugSetNetwork('wifi');
    dir.deleteSync(recursive: true);
  });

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

  testWidgets('Saved Messages open by source; one saved from a chat is read-only, My Notes takes notes; and as one chat', (tester) async {
    await enterChat(tester, 1001);
    expect(find.byType(SavedMessagesPage), findsOneWidget);
    expect(find.text('我的笔记'), findsOneWidget);
    expect(find.text('科技日报'), findsOneWidget);
    expect(find.text('林 晓彤'), findsOneWidget);

    await tester.tap(find.text('科技日报'));
    await flush(tester);
    expect(find.byType(ChatPage), findsOneWidget);
    expect(find.byType(MessageBubble), findsOneWidget, reason: 'only what was saved from there');
    expect(find.text('这里是从「科技日报」收藏的消息'), findsOneWidget);
    await tester.pageBack();
    await flush(tester);

    await tester.tap(find.text('我的笔记'));
    await flush(tester);
    await tester.enterText(find.byType(TextField).last, '买牛奶');
    await flush(tester);
    await tester.tap(find.byIcon(Icons.arrow_upward));
    await flush(tester);
    expect(find.textContaining('买牛奶', findRichText: true), findsOneWidget);
    await tester.pageBack();
    await flush(tester);
    expect(find.textContaining('买牛奶'), findsOneWidget, reason: 'the newest note shows on its row');

    await tester.tap(find.byTooltip('更多'));
    await flush(tester);
    await tester.tap(find.text('以消息形式查看'));
    await flush(tester);
    expect(find.byType(SavedMessagesPage), findsNothing);
    expect(Extras.instance.savedAsOneChat, isTrue);
    await tester.tap(find.byTooltip('按来源分组查看'));
    await flush(tester);
    expect(find.byType(SavedMessagesPage), findsOneWidget);
    await close(tester);
  });

  testWidgets('auto-download: rules per network; a photo waits for a tap where photos are off', (tester) async {
    final a = AutoDownload.instance;
    a.setRules(mobile: true, rules: AutoDownloadRules.mobileDefault.copyWith(photos: false, videoMb: 10));
    a.debugSetNetwork('cellular');
    expect(a.photos, isFalse);
    expect(a.video(5 << 20), isTrue);
    expect(a.video(20 << 20), isFalse);
    a.debugSetNetwork('wifi');
    expect(a.photos, isTrue);
    expect(a.video(5 << 20), isFalse, reason: 'videos wait on Wi-Fi unless set');

    a.debugSetNetwork('cellular');
    final photo = {
      '@type': 'message',
      'id': 5,
      'chat_id': 1002,
      'is_outgoing': false,
      'content': {
        '@type': 'messagePhoto',
        'photo': {
          '@type': 'photo',
          'sizes': [
            {
              '@type': 'photoSize',
              'type': 'x',
              'width': 800,
              'height': 600,
              'photo': {
                '@type': 'file',
                'id': 987654,
                'size': 120000,
                'local': {'@type': 'localFile', 'path': '', 'is_downloading_completed': false},
              },
            },
          ],
        },
      },
    };
    await show(
      tester,
      Scaffold(
        body: PhotoContent(session: session, message: photo, content: photo['content'] as Json, maxWidth: 300),
      ),
    );
    expect(find.byIcon(Icons.arrow_downward_rounded), findsOneWidget);
    await close(tester);

    await show(tester, const AutoDownloadPage(mobile: false));
    await tester.tap(find.text('视频'));
    await flush(tester);
    await tester.tap(find.text('50 MB 以内'));
    await flush(tester);
    expect(Extras.instance.autoDownloadWifi.videoMb, 50);
    await close(tester);
  });

  testWidgets('a chat theme both see: picked in the profile, drawn in the chat', (tester) async {
    await show(tester, ChatInfoPage(session: session, chatId: 1002));
    await tester.scrollUntilVisible(find.text('聊天主题'), 300);
    await tester.tap(find.text('聊天主题'));
    await flush(tester);
    await tester.tap(find.text('🐥'));
    await flush(tester);
    expect(session.chats[1002]!.o('theme')?.s('name'), '🐥');
    await close(tester);

    await enterChat(tester, 1002);
    final scope = tester.widget<ChatThemeBackground>(find.byType(ChatThemeBackground));
    expect(scope.colors, const [Color(0xFFFFF4B8), Color(0xFFFFE07A)]);
    final bubble = find.byType(MessageBubble).first;
    expect(Theme.of(tester.element(bubble)).extension<BubbleColors>()!.outgoing, const Color(0xFFFFE680));
    await close(tester);
  });

  testWidgets('search, before typing: frequent contacts and recent chats; what is opened is remembered', (tester) async {
    await show(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => SearchPage(session: session))),
              child: const Text('search'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('search'));
    await flush(tester);
    expect(find.text('常用联系人'), findsOneWidget);
    expect(find.text('最近打开'), findsOneWidget);
    expect(find.text('Flutter 中文交流群'), findsOneWidget);

    await tester.tap(find.text('Alex'));
    await flush(tester);
    await tester.pageBack();
    await flush(tester);
    await tester.pageBack();
    await flush(tester);
    await tester.tap(find.text('search'));
    await flush(tester);
    expect(find.text('最近搜索'), findsOneWidget);
    expect(find.text('Alex Chen'), findsOneWidget);
    await tester.tap(find.text('清除'));
    await flush(tester);
    expect(find.text('最近打开'), findsOneWidget);
    await close(tester);
  });
}
