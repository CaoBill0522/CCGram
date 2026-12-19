// Round video messages: recorded on a screen over the chat (here with a
// stand-in for the phone's camera), looked at again, and sent.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/core/video_note_camera.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:ccgram/ui/chat/chat_page.dart';
import 'package:ccgram/ui/chat/message_bubble.dart';
import 'package:ccgram/ui/chat/video_note_recorder.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A camera that records what it is told to.
class FakeCamera implements VideoNoteCamera {
  FakeCamera({this.problem, this.seconds = 5});

  final CameraProblem? problem;
  double seconds;
  final calls = <String>[];
  String? path;

  @override
  Future<CameraFeed> open({bool front = true}) async {
    calls.add('open');
    if (problem != null) throw CameraUnavailable(problem!);
    return (texture: -1, width: 480.0, height: 640.0, sound: true);
  }

  @override
  Future<CameraFeed?> flip() async {
    calls.add('flip');
    return (texture: -1, width: 480.0, height: 640.0, sound: true);
  }

  @override
  Future<void> start(String path) async {
    calls.add('start');
    this.path = path;
  }

  @override
  Future<RecordedNote?> stop() async {
    calls.add('stop');
    File(path!).writeAsBytesSync(List.filled(2048, 0));
    return (path: path!, duration: seconds, length: 384, thumbnail: null);
  }

  @override
  Future<void> cancel() async => calls.add('cancel');

  @override
  Future<void> close() async => calls.add('close');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;
  late FakeCamera camera;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('round');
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
    camera = FakeCamera();
    VideoNoteCamera.create = () => camera;
  });
  tearDown(() {
    VideoNoteCamera.create = NativeVideoNoteCamera.new;
    dir.deleteSync(recursive: true);
  });

  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> openRecorder(WidgetTester tester) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(App.settings, Brightness.light),
        home: ChatPage(session: session, chatId: 1002),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('更多'));
    await flush(tester);
    await tester.tap(find.descendant(of: find.byType(GridView), matching: find.text('视频消息')));
    await flush(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  List<Json> sentNotes(WidgetTester tester) => [
    for (final b in tester.widgetList<MessageBubble>(find.byType(MessageBubble)))
      if (b.message.o('content')?.type == 'messageVideoNote' && b.message.b('is_outgoing')) b.message,
  ];

  testWidgets('a round video is recorded, looked at again, and sent', (tester) async {
    await openRecorder(tester);
    expect(find.byType(VideoNoteRecorderPage), findsOneWidget);
    expect(find.text('最长 60 秒'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('record')));
    await flush(tester);
    expect(camera.calls, contains('start'));
    await tester.tap(find.byTooltip('切换摄像头'));
    await flush(tester);
    expect(camera.calls, contains('flip'), reason: 'the camera can change while recording');
    await tester.tap(find.byKey(const ValueKey('record')));
    await flush(tester);
    expect(find.text('0:05 · 不满意可以重录'), findsOneWidget);

    await tester.tap(find.byTooltip('发送'));
    await flush(tester);
    expect(find.byType(VideoNoteRecorderPage), findsNothing);
    expect(camera.calls.last, 'close', reason: 'the camera is off once done');
    final note = sentNotes(tester).single.o('content')!.o('video_note')!;
    expect(note.i('duration'), 5);
    expect(note.i('length'), 384);
    await close(tester);
  });

  testWidgets('a recording too short is not kept, and one can be taken again', (tester) async {
    camera.seconds = 0.4;
    await openRecorder(tester);
    await tester.tap(find.byKey(const ValueKey('record')));
    await flush(tester);
    await tester.tap(find.byKey(const ValueKey('record')));
    await flush(tester);
    expect(find.text('录得太短了，至少 1 秒'), findsOneWidget);
    expect(find.text('最长 60 秒'), findsOneWidget);

    camera.seconds = 3;
    await tester.tap(find.byKey(const ValueKey('record')));
    await flush(tester);
    await tester.tap(find.byKey(const ValueKey('record')));
    await flush(tester);
    await tester.tap(find.byTooltip('重录'));
    await flush(tester);
    expect(find.text('最长 60 秒'), findsOneWidget, reason: 'back to recording');
    await tester.tap(find.byTooltip('关闭'));
    await flush(tester);
    expect(sentNotes(tester), isEmpty);
    await close(tester);
  });

  testWidgets('without camera permission it says where to give it', (tester) async {
    camera = FakeCamera(problem: CameraProblem.denied);
    await openRecorder(tester);
    expect(find.text('CCGram 没有相机权限'), findsOneWidget);
    expect(find.text('打开设置'), findsOneWidget);
    await close(tester);
  });
}
