// Message effects (消息特效): a message sent with one shows it by its time and
// plays it when it arrives; the send button's menu offers them in private chats.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:ccgram/ui/chat/message_effects.dart';
import 'package:ccgram/ui/home/chat_list.dart';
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
    dir = Directory.systemTemp.createTempSync('effects');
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

  /// Alex Chen, whose last message came with 🎉 and is not read yet.
  const alex = 1003;

  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> start(WidgetTester tester, int chatId) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(App.settings, Brightness.light),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(onPressed: () => openChat(context, session, chatId), child: const Text('open')),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await flush(tester);
  }

  /// An effect playing over the chat.
  final burst = find.descendant(of: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_PlayOnce'), matching: find.byType(Lottie));

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  testWidgets('an unread message with an effect shows it by its time and plays it once', (tester) async {
    expect(session.effects.reactionIds, hasLength(4));
    expect(session.effects.stickerIds, hasLength(1));
    await start(tester, alex);
    expect(find.byType(EffectBadge), findsOneWidget);
    expect(find.text('🎉'), findsOneWidget);
    // The burst plays over the chat.
    expect(burst, findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));
    expect(burst, findsNothing, reason: 'gone once played');

    // Tapped, it plays again.
    await tester.tap(find.byType(EffectBadge));
    await flush(tester);
    expect(burst, findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await close(tester);
  });

  testWidgets('the send menu offers effects; Premium ones are locked', (tester) async {
    await start(tester, alex);
    await tester.pump(const Duration(seconds: 7));
    await tester.enterText(find.byType(TextField).last, 'Thank you!');
    await flush(tester);
    await tester.longPress(find.byIcon(Icons.arrow_upward));
    await flush(tester);
    expect(find.text('带特效发送'), findsOneWidget);
    expect(find.text('👍'), findsOneWidget);
    expect(find.byIcon(Icons.lock), findsOneWidget, reason: '💎 needs Premium');

    await tester.tap(find.text('💎'));
    await flush(tester);
    expect(find.text('这个特效需要 Telegram Premium'), findsOneWidget);

    await tester.tap(find.text('❤️'));
    await flush(tester);
    final last = session.chats[alex]!.o('last_message')!;
    expect(last.at(['content', 'text', 'text']), 'Thank you!');
    expect(last.i('effect_id'), 6102);
    expect(find.text('❤️'), findsOneWidget, reason: 'by the time of the message just sent');
    await tester.pump(const Duration(seconds: 7));
    await close(tester);
  });

  testWidgets('no effects in groups', (tester) async {
    await start(tester, -20);
    await tester.enterText(find.byType(TextField).last, 'hi');
    await flush(tester);
    await tester.longPress(find.byIcon(Icons.arrow_upward));
    await flush(tester);
    expect(find.text('静默发送'), findsOneWidget);
    expect(find.text('带特效发送'), findsNothing);
    await close(tester);
  });
}
