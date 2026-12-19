// GIFs: the panel's GIF tab (saved, then trending from the search bot), the
// search page, sending, and saving a GIF someone sent.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:ccgram/ui/chat/chat_page.dart';
import 'package:ccgram/ui/chat/gif_panel.dart';
import 'package:ccgram/ui/chat/message_bubble.dart';
import 'package:ccgram/ui/chat/message_content.dart';
import 'package:ccgram/ui/chat/message_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('gif');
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

  /// The demo's chat with 林晓彤.
  const chat = 1002;

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(App.settings, Brightness.light),
        home: ChatPage(session: session, chatId: chat),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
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

  Future<List<int>> saved() async => [for (final a in (await session.send('getSavedAnimations')).l('animations')) a.o('animation')!.i('id')];

  /// The GIFs sent into the chat, newest last.
  List<Json> sentGifs(WidgetTester tester) => [
    for (final b in tester.widgetList<MessageBubble>(find.byType(MessageBubble)))
      if (b.message.o('content')?.type == 'messageAnimation' && b.message.b('is_outgoing')) b.message,
  ];

  Future<void> openGifTab(WidgetTester tester) async {
    await tester.tap(find.byTooltip('表情'));
    await settle(tester);
    await tester.tap(find.text('GIF'));
    await settle(tester);
  }

  /// A trending GIF in the panel (the search bot's result [id]), scrolled into view.
  Future<Finder> trending(WidgetTester tester, String id) async {
    final cell = find.byWidgetPredicate(
      (w) => w.key is ValueKey && (w.key! as ValueKey).value is (String, int, String?) && ((w.key! as ValueKey).value as (String, int, String?)).$3 == id,
    );
    await tester.scrollUntilVisible(
      cell,
      80,
      scrollable: find.descendant(of: find.byType(GifTab), matching: find.byType(Scrollable)),
    );
    await tester.pump(const Duration(milliseconds: 300));
    return find.descendant(of: cell, matching: find.byType(GifContent));
  }

  testWidgets('the GIF tab shows saved GIFs, then trending ones; one tapped is sent and kept first among the saved', (tester) async {
    await open(tester);
    await openGifTab(tester);
    expect(find.text('已保存的 GIF'), findsOneWidget);
    expect(find.text('热门 GIF'), findsOneWidget);
    final gif = await trending(tester, 'g1');
    final animation = tester.widget<GifContent>(gif).animation;
    await tester.tap(gif);
    await settle(tester);

    final sent = sentGifs(tester);
    expect(sent, isNotEmpty, reason: 'sent into the chat');
    expect(sent.first.o('content')!.o('animation')!.o('animation')!.i('id'), animation.o('animation')!.i('id'));
    final ids = await tester.runAsync(saved);
    expect(ids!.first, animation.o('animation')!.i('id'), reason: 'and saved, first');
    // The panel shows it there at once.
    await tester.drag(find.descendant(of: find.byType(GifTab), matching: find.byType(Scrollable)), const Offset(0, 600));
    await settle(tester);
    final firstSaved = find.descendant(of: find.byType(GifTab), matching: find.byType(GifContent)).first;
    expect(tester.widget<GifContent>(firstSaved).animation.o('animation')!.i('id'), animation.o('animation')!.i('id'));
    await close(tester);
  });

  testWidgets('searching finds GIFs by word, and the one picked is sent', (tester) async {
    await open(tester);
    await openGifTab(tester);
    await tester.tap(find.byTooltip('搜索 GIF'));
    await settle(tester);
    expect(find.byType(GifSearchPage), findsOneWidget);
    await tester.enterText(find.descendant(of: find.byType(GifSearchPage), matching: find.byType(TextField)), '狗');
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);
    final found = find.descendant(of: find.byType(GifSearchPage), matching: find.byType(GifContent));
    expect(found, findsOneWidget, reason: 'only the dog');
    await tester.tap(found);
    await settle(tester);
    expect(find.byType(GifSearchPage), findsNothing);
    expect(sentGifs(tester).single.o('content')!.o('animation')!.s('file_name'), 'dog.mp4');
    await close(tester);
  });

  testWidgets('a GIF in the chat can be saved from its menu', (tester) async {
    await open(tester);
    await openGifTab(tester);
    await tester.tap(await trending(tester, 'g3'));
    await settle(tester);
    final gif = sentGifs(tester).single.o('content')!.o('animation')!.o('animation')!.i('id');
    // Taken out of the saved ones, to be saved again.
    await tester.runAsync(
      () => session.send('removeSavedAnimation', {
        'animation': {'@type': 'inputFileId', 'id': gif},
      }),
    );
    expect(await tester.runAsync(saved), isNot(contains(gif)));

    final bubble = find.ancestor(of: find.byType(GifContent), matching: find.byType(PressLift)).first;
    await tester.longPress(bubble);
    await settle(tester);
    await tester.tap(find.text('保存 GIF'));
    await settle(tester);
    expect(find.text('已保存到 GIF'), findsOneWidget);
    expect((await tester.runAsync(saved))!.first, gif);
    await close(tester);
  });
}
