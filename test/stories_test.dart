// Stories (快拍): the bar over the chat list, watching them, answering one,
// posting one's own, and seeing who saw it.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:ccgram/ui/stories/stories_bar.dart';
import 'package:ccgram/ui/stories/story_media.dart';
import 'package:ccgram/ui/stories/story_viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('stories');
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

  /// In the demo: 林晓彤 has two stories up (the second not seen), 科技日报 one.
  const friend = 1002, channel = -1030, me = 1001;

  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> show(WidgetTester tester, Widget body) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(App.settings, Brightness.light),
        home: Scaffold(body: body),
      ),
    );
    await flush(tester);
  }

  /// [page] opened over a page of its own, as from the app (it may close).
  Future<void> open(WidgetTester tester, Widget page) async {
    await tester.runAsync(session.stories.load);
    await show(tester, const SizedBox());
    Navigator.of(tester.element(find.byType(SizedBox).first)).push(MaterialPageRoute<void>(builder: (_) => page));
    await flush(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  testWidgets('the bar shows who has stories; watching starts at the unseen one and goes on to the next person', (tester) async {
    await show(tester, Column(children: [StoriesBar(session: session)]));
    expect(find.text('我的快拍'), findsOneWidget);
    expect(find.text('林 晓彤'), findsOneWidget);
    expect(find.text('科技日报'), findsOneWidget);
    expect(session.stories.hasUnseen(friend), isTrue);

    await tester.tap(find.text('林 晓彤'));
    await flush(tester);
    expect(find.byType(StoryViewerPage), findsOneWidget);
    expect(find.text('下山啦'), findsOneWidget, reason: 'the story not seen yet, not the first');
    expect(session.stories.hasUnseen(friend), isFalse, reason: 'seen now');

    // The right of the screen: on to the next person's.
    await tester.tapAt(const Offset(360, 400));
    await flush(tester);
    await tester.pump(const Duration(milliseconds: 400));
    await flush(tester);
    expect(find.text('本周科技要闻'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a story is answered in the chat with whoever posted it, and liked', (tester) async {
    await open(tester, StoryViewerPage(session: session, posters: const [friend], storyId: 1));
    expect(find.text('山顶的日出'), findsOneWidget);
    await tester.tap(find.byTooltip('喜欢'));
    await flush(tester);
    expect(find.byTooltip('取消喜欢'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '好美');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await flush(tester);
    expect(find.text('已发送'), findsOneWidget);
    final history = await tester.runAsync(
      () => session.send('getChatHistory', {'chat_id': friend, 'from_message_id': 0, 'offset': 0, 'limit': 5, 'only_local': false}),
    );
    expect(history!.l('messages').first.o('content')?.o('text')?.s('text'), '好美');
    await close(tester);
  });

  testWidgets('a story of one’s own is posted, shows who saw it, and can be deleted', (tester) async {
    final original = StoryMedia.preparePhoto;
    StoryMedia.preparePhoto = (path) async => (path: path, duration: 0.0, sound: false);
    addTearDown(() => StoryMedia.preparePhoto = original);
    final picture = '${Directory.systemTemp.path}/ccgram_demo_story_1.png';
    await open(tester, StoryComposePage(session: session, path: picture, video: false));
    await tester.enterText(find.byType(TextField), '今天的晚霞');
    await tester.tap(find.text('我的联系人'));
    await tester.pump();
    await tester.tap(find.text('发布'));
    await flush(tester);
    expect(session.stories.storyIds(me), [1]);
    expect(myStoryChat(session), me);
    // The note that it is on its way goes, uncovering the bottom of the screen.
    await tester.pump(const Duration(seconds: 10));

    await open(tester, StoryViewerPage(session: session, posters: const [me]));
    expect(find.text('今天的晚霞'), findsOneWidget);
    expect(find.text('我的快拍'), findsOneWidget);
    await tester.tap(find.text('2 人看过'));
    await flush(tester);
    expect(find.text('林 晓彤'), findsOneWidget);
    expect(find.text('❤️'), findsOneWidget);
    await tester.tapAt(const Offset(200, 60));
    await flush(tester);

    await tester.tap(find.byTooltip('删除'));
    await flush(tester);
    await tester.tap(find.widgetWithText(TextButton, '删除'));
    await flush(tester);
    expect(session.stories.storyIds(me), isEmpty);
    await close(tester);
  });

  testWidgets('the channel’s story can’t be answered', (tester) async {
    await open(tester, StoryViewerPage(session: session, posters: const [channel]));
    expect(find.text('本周科技要闻'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await close(tester);
  });
}
