// Holding a message lifts it out over the blurred chat with its menu, as iOS
// does, instead of a sheet from the bottom.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/format.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:ccgram/ui/chat/chat_page.dart';
import 'package:ccgram/ui/chat/message_bubble.dart';
import 'package:ccgram/ui/chat/message_menu.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('menu');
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

  /// What was put on the clipboard.
  String? copied;

  Future<void> open(WidgetTester tester) async {
    copied = null;
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(App.settings, Brightness.light),
        home: ChatPage(session: session, chatId: session.chats.chats.keys.first),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  /// A plain text message fully on screen, and its text.
  (Finder, String) textMessage(WidgetTester tester) {
    for (final element in find.byType(MessageBubble).evaluate()) {
      final bubble = element.widget as MessageBubble;
      if (bubble.message.o('content')?.type != 'messageText' || bubble.album != null || bubble.message.o('sending_state') != null) continue;
      final lift = find.descendant(of: find.byWidget(bubble), matching: find.byType(PressLift));
      if (lift.evaluate().isEmpty) continue;
      final rect = tester.getRect(lift);
      if (rect.top > 120 && rect.bottom < 700) return (lift, contentText(bubble.message.o('content')));
    }
    throw StateError('no text message on screen');
  }

  bool shown(WidgetTester tester, Finder lift) => tester.widget<Visibility>(find.descendant(of: lift, matching: find.byType(Visibility)).first).visible;

  testWidgets('holding a message lifts it out with its menu; letting go keeps the menu', (tester) async {
    await open(tester);
    final (message, _) = textMessage(tester);
    final thumbs = find.text('👍').evaluate().length;
    await tester.longPress(message);
    await settle(tester);
    expect(find.byType(BottomSheet), findsNothing, reason: 'no sheet from the bottom any more');
    expect(find.text('回复'), findsOneWidget);
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('👍'), findsNWidgets(thumbs + 1), reason: 'the reactions above it');
    expect(shown(tester, message), isFalse, reason: 'the bubble in the chat gives way to its lifted copy');

    // A tap on the blurred chat closes it, and the bubble is back in its place.
    await tester.tapAt(const Offset(201, 4));
    await settle(tester);
    expect(find.text('回复'), findsNothing);
    expect(shown(tester, message), isTrue);
    await close(tester);
  });

  testWidgets('tapping an item does it', (tester) async {
    await open(tester);
    final (message, text) = textMessage(tester);
    await tester.longPress(message);
    await settle(tester);
    await tester.tap(find.text('复制'));
    await settle(tester);
    expect(copied, text);
    expect(find.text('回复'), findsNothing, reason: 'the menu closes');
    expect(shown(tester, message), isTrue);
    await close(tester);
  });

  testWidgets('sliding the finger onto an item and letting go chooses it', (tester) async {
    await open(tester);
    final (message, text) = textMessage(tester);
    final finger = await tester.startGesture(tester.getCenter(message));
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await settle(tester);
    expect(find.text('复制'), findsOneWidget, reason: 'the menu is open while the finger is still down');
    final target = tester.getCenter(find.text('复制'));
    await finger.moveTo(target - const Offset(0, 20));
    await tester.pump();
    await finger.moveTo(target);
    await tester.pump();
    await finger.up();
    await settle(tester);
    expect(copied, text);
    expect(find.text('回复'), findsNothing);
    await close(tester);
  });
}
