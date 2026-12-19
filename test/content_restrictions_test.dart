import 'dart:io';

import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/content_restrictions.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/format.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/ui/widgets/sensitive_cover.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('restrictions');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    Extras.instance = Extras(prefs);
    session = await Session.startDemo('demo', AppConfig(), AppSettings(prefs));
    // The demo's chats, users and channels arrive as updates.
    await pumpEventQueue();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Map<String, dynamic> message(int chatId, {Map<String, dynamic>? restriction}) => {
    '@type': 'message',
    'id': 7,
    'chat_id': chatId,
    'content': {
      '@type': 'messageText',
      'text': {'@type': 'formattedText', 'text': '你好', 'entities': <dynamic>[]},
    },
    'restriction_info': ?restriction,
  };

  test('channels and supergroups reach the store (updateSupergroup used to be dropped)', () {
    expect(session.users.supergroups[30]?['member_count'], 128400);
  });

  // In the demo, 深夜频道 (-1033) is kept out of iOS apps; 科技日报 (-1030) is not.
  test('a chat kept out of iOS apps shows Telegram’s reason instead of its messages', () {
    final reason = chatRestriction(session, session.chats.chats[-1033]);
    expect(reason, contains('pornographic'));
    expect(messageRestriction(session, message(-1033)), reason);
    expect(messagePreview(session, message(-1033)), reason);
    expect(chatRestriction(session, session.chats.chats[-1030]), isNull);
    expect(messagePreview(session, message(-1030)), '你好');
  });

  test('a single message can be kept out too', () {
    final m = message(-1030, restriction: {'@type': 'restrictionInfo', 'restriction_reason': 'Not on iOS.', 'has_sensitive_content': false});
    expect(messageRestriction(session, m), 'Not on iOS.');
    expect(messagePreviewFull(session, m), 'Not on iOS.');
    expect(isSensitive(session, m), isFalse);
  });

  test('18+ media is covered, unless the account chose to see it', () {
    final marked = message(-1030, restriction: {'@type': 'restrictionInfo', 'restriction_reason': '', 'has_sensitive_content': true});
    expect(messageRestriction(session, marked), isNull, reason: 'covered, not hidden');
    expect(isSensitive(session, marked), isTrue);
    expect(isSensitive(session, message(-1030)), isFalse);
    expect(isSensitive(session, message(-1033)), isTrue, reason: 'the whole chat is marked');
    session.users.handle({
      '@type': 'updateOption',
      'name': 'ignore_sensitive_content_restrictions',
      'value': {'@type': 'optionValueBoolean', 'value': true},
    });
    expect(isSensitive(session, marked), isFalse);
  });

  test('a build that sets contentRestrictionsApply turns all of it off', () {
    final marked = message(-1030, restriction: {'@type': 'restrictionInfo', 'restriction_reason': 'Not on iOS.', 'has_sensitive_content': true});
    contentRestrictionsApply = () => false;
    addTearDown(() => contentRestrictionsApply = () => true);
    expect(chatRestriction(session, session.chats.chats[-1033]), isNull);
    expect(messageRestriction(session, marked), isNull);
    expect(isSensitive(session, marked), isFalse);
    expect(messagePreview(session, message(-1033)), '你好');
  });

  testWidgets('a covered photo shows once the user agrees to see it', (tester) async {
    final marked = message(-1030, restriction: {'@type': 'restrictionInfo', 'restriction_reason': '', 'has_sensitive_content': true});
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GestureDetector(
            onTap: () => opened++,
            child: SensitiveCover(
              session: session,
              message: marked,
              child: const SizedBox(width: 200, height: 150, child: Text('照片')),
            ),
          ),
        ),
      ),
    );
    expect(find.text('18+ 内容 · 点击查看'), findsOneWidget);
    await tester.tap(find.text('18+ 内容 · 点击查看'));
    await tester.pumpAndSettle();
    expect(opened, 0, reason: 'the cover takes the tap, the photo does not open');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('18+ 内容 · 点击查看'), findsOneWidget);

    await tester.tap(find.text('18+ 内容 · 点击查看'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('显示'));
    await tester.pumpAndSettle();
    expect(find.text('18+ 内容 · 点击查看'), findsNothing);
    expect(SensitiveCover.covers(session, marked), isFalse, reason: 'stays shown while the app runs');
    await tester.tap(find.text('照片'));
    expect(opened, 1);
  });
}
