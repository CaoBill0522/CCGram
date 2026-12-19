// 图文混排: photos picked in the panel wait in the input field, counted on the
// album button, and go out with the text as one message. And the voice panel
// that the microphone button opens in the keyboard's place.
import 'dart:convert';
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/ui/chat/chat_page.dart';
import 'package:ccgram/ui/chat/message_bubble.dart';
import 'package:ccgram/ui/chat/photo_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;
  late List<String> photos;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('mixed');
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
    // A one-pixel PNG, twice.
    final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');
    photos = [for (var i = 0; i < 2; i++) (File('${dir.path}/p$i.png')..writeAsBytesSync(png)).path];
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> open(WidgetTester tester, {MediaDraft? draft}) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(App.settings, Brightness.light),
        home: ChatPage(session: session, chatId: session.chats.chats.keys.first, draft: draft),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  /// Long enough for a panel waiting for a keyboard that never comes (there is
  /// none in tests) to give up and fold away.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  Finder albumBadge() => find.descendant(of: find.byTooltip('相册'), matching: find.byType(Badge));

  testWidgets('photos waiting to go out are counted on the album button and shown in the field', (tester) async {
    final draft = MediaDraft()..addFiles([for (final p in photos) (p, 'photo')]);
    await open(tester, draft: draft);
    expect(tester.widget<Badge>(albumBadge()).isLabelVisible, isTrue);
    expect(find.descendant(of: albumBadge(), matching: find.text('2')), findsOneWidget);
    expect(find.text('写点文字，和图片一起发送'), findsOneWidget, reason: 'the field says the text goes with the photos');
    expect(find.byIcon(Icons.arrow_upward), findsOneWidget, reason: 'photos alone can be sent');

    // The cross on one leaves it out.
    await tester.tap(find.byIcon(Icons.close_rounded).first);
    await settle(tester);
    expect(draft.length, 1);
    expect(find.descendant(of: albumBadge(), matching: find.text('1')), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded).first);
    await settle(tester);
    expect(draft.isEmpty, isTrue);
    expect(tester.widget<Badge>(albumBadge()).isLabelVisible, isFalse);
    expect(find.text('消息'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_upward), findsNothing);
    await close(tester);
  });

  testWidgets('the text and the photos go out as one message', (tester) async {
    final draft = MediaDraft()..addFiles([for (final p in photos) (p, 'photo')]);
    await open(tester, draft: draft);
    await tester.enterText(find.byType(TextField).last, '周末的照片');
    await settle(tester);
    await tester.tap(find.byIcon(Icons.arrow_upward));
    // Reading the pictures' sizes is real work, outside the test's clock.
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(draft.isEmpty, isTrue, reason: 'sent');
    final caption = find.textContaining('周末的照片', findRichText: true);
    expect(caption, findsOneWidget, reason: 'the text shows once, as the caption');
    final album = tester.widgetList<MessageBubble>(find.byType(MessageBubble)).where((b) => b.album != null && b.album!.length == 2);
    expect(album, hasLength(1), reason: 'the two photos are one bubble');
    expect(
      find.descendant(of: find.byWidget(album.single), matching: caption),
      findsOneWidget,
      reason: 'with the text in it',
    );
    expect(tester.widget<TextField>(find.byType(TextField).last).controller!.text, isEmpty);
    expect(tester.widget<Badge>(albumBadge()).isLabelVisible, isFalse);
    await close(tester);
  });

  testWidgets('the microphone opens the voice panel, and again brings the keyboard back', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('语音'));
    await settle(tester);
    expect(find.text('按住说话'), findsOneWidget);
    expect(find.byKey(const ValueKey('hold-to-talk')), findsOneWidget);
    // The input row stays above it.
    expect(find.byType(TextField), findsWidgets);

    await tester.tap(find.byTooltip('语音'));
    await settle(tester);
    expect(find.text('按住说话'), findsNothing);
    final field = tester.widget<TextField>(find.byType(TextField).last);
    expect(field.focusNode!.hasFocus, isTrue, reason: 'back to typing');

    // Tapping the field from the panel does the same.
    await tester.tap(find.byTooltip('语音'));
    await settle(tester);
    expect(find.text('按住说话'), findsOneWidget);
    await tester.tap(find.byType(TextField).last);
    await settle(tester);
    expect(find.text('按住说话'), findsNothing);
    await close(tester);
  });
}
