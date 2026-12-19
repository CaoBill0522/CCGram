// Group voice chats (语音聊天): the bar over a chat with one going on, joining,
// who is speaking or has a hand up, the microphone and camera, running it as
// an admin, leaving and ending; and starting one.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/group_calls.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/dev/demo.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:ccgram/ui/call/group_call_page.dart';
import 'package:ccgram/ui/home/chat_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;
  final navigator = GlobalKey<NavigatorState>();

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('groupcall');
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
    GroupCallService.instance.engine = DemoGroupCallEngine();
    GroupCallService.instance.onShow = (call) =>
        navigator.currentState?.push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => GroupCallPage(call: call)));
  });
  tearDown(() async {
    final call = GroupCallService.instance.current;
    if (call != null) await GroupCallService.instance.leave();
    dir.deleteSync(recursive: true);
  });

  /// Flutter 中文交流群, with a voice chat going on; this account helps run it.
  const group = -1031;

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
        navigatorKey: navigator,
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

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  testWidgets('join from the bar: who speaks, who has a hand up, who shows video; the microphone and camera', (tester) async {
    await start(tester, group);
    expect(find.byType(VideoChatBanner), findsOneWidget);
    expect(find.text('周五晚上闲聊'), findsOneWidget);
    expect(find.text('3 人参加'), findsOneWidget);

    await tester.tap(find.text('加入'));
    await flush(tester);
    expect(find.byType(GroupCallPage), findsOneWidget);
    final call = GroupCallService.instance.current!;
    expect(call.connected, isTrue);
    expect(call.participants, hasLength(4), reason: 'the three there, and this account');
    expect(find.text('正在说话'), findsOneWidget, reason: 'Alex');
    expect(find.text('举手了'), findsOneWidget, reason: '周敏');
    expect(find.text('视频画面'), findsOneWidget, reason: '王磊’s video');
    expect(find.text('点按发言'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.mic_off).last);
    await flush(tester);
    expect(call.muted, isFalse);
    expect(find.text('正在发言'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.videocam_off_outlined));
    await flush(tester);
    expect(call.video, isTrue);
    expect(find.text('前置摄像头'), findsOneWidget, reason: 'this side’s camera');
    expect(call.me?.o('video_info'), isNotNull);

    // Put aside, it goes on.
    await tester.tap(find.byTooltip('收起'));
    await flush(tester);
    expect(find.byType(GroupCallPage), findsNothing);
    expect(GroupCallService.instance.current, same(call));
    expect(find.text('返回'), findsOneWidget, reason: 'the bar now brings it back');
    await close(tester);
  });

  testWidgets('an admin lets someone speak, and ends the voice chat for all', (tester) async {
    await start(tester, group);
    await tester.tap(find.text('加入'));
    await flush(tester);
    await tester.tap(find.descendant(of: find.byType(GroupCallPage), matching: find.textContaining('敏')).first);
    await flush(tester);
    await tester.tap(find.text('允许发言'));
    await flush(tester);
    final zhou = GroupCallService.instance.current!.participants['u6']!;
    expect(zhou.b('is_muted_for_all_users'), isFalse);

    await tester.tap(find.byIcon(Icons.call_end));
    await flush(tester);
    await tester.tap(find.text('结束语音聊天'));
    await flush(tester);
    expect(GroupCallService.instance.current, isNull);
    expect(find.byType(GroupCallPage), findsNothing);
    expect(session.chats[group]!.o('video_chat')?.i('group_call_id'), 0);
    expect(find.byType(VideoChatBanner), findsNothing, reason: 'nothing going on any more');
    await close(tester);
  });

  testWidgets('a voice chat is started where this account may', (tester) async {
    // 每日一图, a channel this account runs, has none yet.
    session.users.supergroups[32]!['status']['rights']['can_manage_video_chats'] = true;
    await start(tester, -1032);
    expect(find.byType(VideoChatBanner), findsNothing, reason: 'none going on');
    final context = tester.element(find.byType(Scaffold).last);
    expect(canStartVideoChat(session, session.chats[-1032]), isTrue);
    expect(canStartVideoChat(session, session.chats[-20]), isFalse, reason: 'a basic group');
    joinOrStartVideoChat(context, session, -1032);
    await flush(tester);
    await tester.tap(find.text('开始'));
    await flush(tester);
    expect(find.byType(GroupCallPage), findsOneWidget);
    expect(GroupCallService.instance.current?.chatId, -1032);
    await close(tester);
  });
}
