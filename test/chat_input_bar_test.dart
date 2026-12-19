// The bar under a chat: typing the first letter brings the send button, and
// nothing else may move.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/ui/chat/chat_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('input_bar');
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

  for (final scale in [0.85, 1.0, 1.3]) {
    testWidgets('at ${(scale * 100).round()}% type size, the send button comes without moving the bar', (tester) async {
      tester.view.physicalSize = const Size(440 * 3, 956 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(App.settings, Brightness.light),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: ChatPage(session: session, chatId: session.chats.chats.keys.first),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      final field = find.byType(TextField).last;
      Rect bar() => tester.getRect(find.ancestor(of: field, matching: find.byType(Material)).first);

      final barBefore = bar();
      final fieldBefore = tester.getRect(field);
      expect(fieldBefore.top - barBefore.top, fieldBefore.left - barBefore.left, reason: 'as far from the top as from the left');
      expect(barBefore.right - fieldBefore.right, fieldBefore.left - barBefore.left, reason: 'as far from the right as from the left');

      await tester.enterText(field, 'a');
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(bar(), barBefore, reason: 'the bar stays where it was');
      final send = tester.getRect(find.ancestor(of: find.byIcon(Icons.arrow_upward), matching: find.byType(InkWell)).first);
      final line = tester.getRect(field);
      expect(send.top, line.top, reason: 'button and field start together');
      expect(send.bottom, line.bottom, reason: 'and end together');
      expect(bar().right - send.right, line.left - bar().left, reason: 'the button keeps the same margin on the right');

      // Several lines: the button stays down by the last one.
      await tester.enterText(field, 'a\nb\nc');
      await tester.pump(const Duration(milliseconds: 500));
      final tall = tester.getRect(field);
      expect(tall.height, greaterThan(line.height));
      expect(tester.getRect(find.ancestor(of: find.byIcon(Icons.arrow_upward), matching: find.byType(InkWell)).first).bottom, tall.bottom);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  }
}
