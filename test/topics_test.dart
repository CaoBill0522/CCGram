// Groups split into topics (话题), and custom emoji (自定义表情): the group
// opens on its topics, each opening on its own; topics are made, pinned and
// closed; the group can be seen as one stream and back. Custom emoji show in
// text, big on their own, in reactions and next to names.
import 'dart:io';
import 'dart:ui' show instantiateImageCodec;

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/custom_emoji.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/forum_topics.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/dev/demo_emoji.dart';
import 'package:ccgram/td/td_client.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:ccgram/ui/chat/chat_page.dart';
import 'package:ccgram/ui/chat/forum_topics_page.dart';
import 'package:ccgram/ui/chat/message_bubble.dart';
import 'package:ccgram/ui/home/chat_list.dart';
import 'package:ccgram/ui/widgets/custom_emoji.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('topics');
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

  /// In the demo: Flutter 开发者社区, a group with topics, where this account
  /// runs the topics.
  const forum = -1035;

  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// Shows a page with a button that opens [forum] as the chat list does.
  Future<void> start(WidgetTester tester, {int? focus}) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(App.settings, Brightness.light),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => openChat(context, session, forum, focusMessageId: focus),
                child: const Text('open'),
              ),
            ),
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

  /// The topic names on screen, top to bottom.
  List<String> topicNames(WidgetTester tester) {
    final rows = tester.widgetList<Text>(find.descendant(of: find.byType(ListView), matching: find.byType(Text)));
    final names = {'General', '公告', '新手提问', '插件推荐', '闲聊', '每日打卡', '周末分享'};
    return [
      for (final t in rows)
        if (names.contains(t.data)) t.data!,
    ];
  }

  /// The messages of the chat on screen, newest first.
  List<Json> messages(WidgetTester tester) => [for (final b in tester.widgetList<MessageBubble>(find.byType(MessageBubble))) b.message];

  testWidgets('the group opens on its topics: pinned first, then the latest; a topic opens on its own messages and takes new ones', (tester) async {
    await start(tester);
    expect(find.byType(ForumTopicsPage), findsOneWidget);
    expect(find.text('Flutter 开发者社区'), findsOneWidget);
    expect(topicNames(tester), ['公告', '新手提问', '闲聊', 'General', '每日打卡', '插件推荐']);
    expect(find.byIcon(Icons.lock_outline), findsOneWidget, reason: '插件推荐 is closed');
    expect(find.text('@'), findsOneWidget, reason: 'a mention in 新手提问');

    await tester.tap(find.text('新手提问'));
    await flush(tester);
    expect(find.byType(ChatPage), findsOneWidget);
    final shown = messages(tester);
    expect(shown.every((m) => forumTopicIdOf(m) == 3), isTrue, reason: 'only this topic’s messages');
    expect(shown.where((m) => m.o('content')?.type == 'messageText'), hasLength(3));
    expect(find.text('以下是未读消息'), findsOneWidget, reason: 'it opens where the unread ones start');

    await tester.enterText(find.byType(TextField).last, '试试 flutter clean');
    await flush(tester);
    await tester.tap(find.byIcon(Icons.arrow_upward));
    await flush(tester);
    expect(forumTopicIdOf(messages(tester).first), 3, reason: 'sent into the topic');
    expect(session.topics.topic(forum, 3)?.o('last_message')?.at(['content', 'text', 'text']), '试试 flutter clean');

    // Back on the list: it is read, and has the new message.
    await tester.pageBack();
    await flush(tester);
    expect(find.textContaining('试试 flutter clean'), findsOneWidget);
    await close(tester);
  });

  testWidgets('topics are made, pinned and closed; a closed one cannot be written in by everyone', (tester) async {
    await start(tester);
    await tester.tap(find.byTooltip('新建话题'));
    await flush(tester);
    await tester.enterText(find.byType(TextField), '周末分享');
    await tester.pump();
    await tester.tap(find.text('创建'));
    await flush(tester);
    expect(find.byType(ChatPage), findsOneWidget, reason: 'the new topic opens');
    expect(find.text('周末分享'), findsOneWidget);
    expect(find.textContaining('创建了话题「周末分享」'), findsOneWidget);
    await tester.pageBack();
    await flush(tester);
    expect(topicNames(tester).take(2), ['公告', '周末分享']);

    await tester.longPress(find.text('每日打卡'));
    await flush(tester);
    await tester.tap(find.text('置顶'));
    await flush(tester);
    expect(topicNames(tester).take(2), ['公告', '每日打卡'], reason: 'pinned topics come first');

    await tester.longPress(find.text('闲聊'));
    await flush(tester);
    await tester.tap(find.text('关闭话题'));
    await flush(tester);
    expect(session.topics.topic(forum, 5)?.o('info')?.b('is_closed'), isTrue);

    // As a member who does not run the topics, a closed one is read-only.
    session.users.supergroups[35]!['status'] = {'@type': 'chatMemberStatusMember'};
    await tester.tap(find.text('插件推荐'));
    await flush(tester);
    expect(find.text('话题已关闭'), findsOneWidget);
    await close(tester);
  });

  testWidgets('seen as one stream, each message says its topic; and back to the topics', (tester) async {
    await start(tester);
    await tester.tap(find.byTooltip('更多'));
    await flush(tester);
    await tester.tap(find.text('以消息形式查看'));
    await flush(tester);
    expect(find.byType(ForumTopicsPage), findsNothing);
    expect(find.byType(ChatPage), findsOneWidget);
    expect(find.byType(TopicLabel), findsWidgets);
    expect(session.chats[forum]!.b('view_as_topics'), isFalse);

    await tester.tap(find.byTooltip('以话题形式查看'));
    await flush(tester);
    expect(find.byType(ForumTopicsPage), findsOneWidget);
    expect(session.chats[forum]!.b('view_as_topics'), isTrue);
    await close(tester);
  });

  testWidgets('a message found elsewhere opens in its topic', (tester) async {
    final history = await tester.runAsync(
      () => session.send('getForumTopicHistory', {'chat_id': forum, 'forum_topic_id': 3, 'from_message_id': 0, 'offset': 0, 'limit': 10}),
    );
    final inHelp = history!.l('messages').last;
    await start(tester, focus: inHelp.i('id'));
    expect(find.byType(ForumTopicsPage), findsNothing);
    final page = tester.widget<ChatPage>(find.byType(ChatPage));
    expect(page.thread?.isTopic, isTrue);
    expect(page.thread?.id, 3);
    await close(tester);
  });

  testWidgets('custom emoji: in text, big on their own, in reactions, and next to names', (tester) async {
    await start(tester);
    await tester.tap(find.text('闲聊'));
    await flush(tester);
    final emoji = tester.widgetList<CustomEmoji>(find.byType(CustomEmoji)).toList();
    expect(emoji.where((e) => e.id == DemoEmoji.ball).map((e) => e.size), [96], reason: 'a message of one custom emoji shows it big, and only so');
    expect(emoji.where((e) => e.id == DemoEmoji.heart && e.size == 20), hasLength(1), reason: 'in the line of text');
    expect(emoji.where((e) => e.id == DemoEmoji.heart && e.size == 18), hasLength(1), reason: 'as a reaction');
    expect(emoji.where((e) => e.id == DemoEmoji.star), isNotEmpty, reason: 'Alex’s emoji status by his name');
    // They are fetched, and drawn as the stickers they are.
    await flush(tester);
    expect(session.customEmoji.cached(DemoEmoji.ball)?.o('format')?.type, 'stickerFormatTgs');
    await close(tester);
  });

  test('the demo’s animated emoji are Lottie files that play', () async {
    for (final id in [DemoEmoji.star, DemoEmoji.ball]) {
      final (path, _) = DemoEmoji.file(id);
      final composition = await LottieComposition.fromBytes(File(path).readAsBytesSync(), decoder: LottieComposition.decodeGZip);
      expect(composition.duration, const Duration(seconds: 2));
    }
    for (final id in [DemoEmoji.heart, DemoEmoji.check]) {
      final (path, _) = DemoEmoji.file(id);
      final codec = await instantiateImageCodec(File(path).readAsBytesSync());
      final frame = await codec.getNextFrame();
      expect(frame.image.width, 160);
    }
  });

  test('custom emoji are asked for together, and only once', () async {
    final asked = <List<int>>[];
    final store = CustomEmojiStore(
      TdClient.fake((type, params) {
        final ids = params.li('custom_emoji_ids');
        asked.add(ids);
        return {
          '@type': 'stickers',
          'stickers': [
            for (final id in ids)
              if (DemoEmoji.plain.containsKey(id))
                {
                  '@type': 'sticker',
                  'emoji': DemoEmoji.plain[id],
                  'full_type': {'@type': 'stickerFullTypeCustomEmoji', 'custom_emoji_id': '$id'},
                },
          ],
        };
      }),
    );
    final a = store.get(DemoEmoji.star), b = store.get(DemoEmoji.heart), c = store.get(DemoEmoji.star);
    expect((await a)?.o('full_type')?.i('custom_emoji_id'), DemoEmoji.star);
    expect((await b)?.s('emoji'), '❤️');
    expect(await c, same(await a));
    expect(store.cached(DemoEmoji.heart), isNotNull);
    expect(await store.get(424242), isNull, reason: 'one Telegram does not know');
    expect(await store.get(424242), isNull, reason: 'and is not asked for again');
    expect(asked, [
      [DemoEmoji.star, DemoEmoji.heart],
      [424242],
    ]);
  });

  test('a text made only of custom emoji is shown big; with words in it, it is not', () {
    Json text(String s, List<(int, int, int)> emoji) => {
      'text': s,
      'entities': [
        for (final (offset, length, id) in emoji)
          {
            'offset': offset,
            'length': length,
            'type': {'@type': 'textEntityTypeCustomEmoji', 'custom_emoji_id': '$id'},
          },
      ],
    };
    expect(customEmojiOnly(text('⭐', [(0, 1, 1)])), [(1, '⭐')]);
    expect(customEmojiOnly(text('⭐ ❤️', [(0, 1, 1), (2, 2, 2)])), [(1, '⭐'), (2, '❤️')]);
    expect(customEmojiOnly(text('好 ⭐', [(2, 1, 1)])), isNull);
    expect(customEmojiOnly(text('⭐⭐⭐⭐', [(0, 1, 1), (1, 1, 1), (2, 1, 1), (3, 1, 1)])), isNull, reason: 'more than three');
  });
}
