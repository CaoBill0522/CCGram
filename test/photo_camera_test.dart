// Taking a photo in a card over the chat (here with a stand-in for the phone's
// camera): the shutter, the photo to look at, taking it again, sending it.
import 'dart:io';

import 'package:ccgram/app.dart';
import 'package:ccgram/core/photo_camera.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/ui/chat/photo_camera_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A camera that writes down what it is told to do.
class FakeCamera implements PhotoCamera {
  FakeCamera({this.problem, this.hasFlash = true});

  final CameraProblem? problem;
  final bool hasFlash;
  final calls = <String>[];
  bool front = false;

  /// The size of the frames it sends: on their side when wider than tall.
  double width = 1080, height = 1440;

  /// Negative has no picture; anything else is drawn as the camera's.
  int texture = -1;

  @override
  void Function(double width, double height)? onFrameSize;

  PhotoFeed get _feed => (texture: texture, width: width, height: height, front: front, flash: hasFlash && !front);

  @override
  Future<PhotoFeed> open({bool front = false}) async {
    calls.add('open');
    if (problem != null) throw CameraUnavailable(problem!);
    return _feed;
  }

  @override
  Future<PhotoFeed?> flip() async {
    calls.add('flip');
    front = !front;
    return _feed;
  }

  @override
  Future<TakenPhoto> capture(String path, {required double aspect, PhotoFlash flash = PhotoFlash.off}) async {
    calls.add('capture ${aspect.toStringAsFixed(3)} ${flash.name}');
    // The smallest GIF there is: something for the review to show.
    File(path).writeAsBytesSync(const [
      0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x01, 0x00, 0x01, 0x00, 0x80, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x21, 0xF9, 0x04, 0x01, 0x00, //
      0x00, 0x00, 0x00, 0x2C, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00, 0x02, 0x02, 0x44, 0x01, 0x00, 0x3B,
    ]);
    return (path: path, width: 1600, height: 1200);
  }

  @override
  Future<void> close() async => calls.add('close');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late FakeCamera camera;
  String? result;
  var closed = false;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('photo');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    SharedPreferences.setMockInitialValues({});
    App.settings = AppSettings(await SharedPreferences.getInstance());
    result = null;
    closed = false;
  });
  tearDown(() {
    PhotoCamera.create = DemoPhotoCamera.new;
    dir.deleteSync(recursive: true);
  });

  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester, FakeCamera with_) async {
    camera = with_;
    PhotoCamera.create = () => camera;
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () async {
                  result = await showPhotoCamera(context);
                  closed = true;
                },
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

  testWidgets('a card over the lower half of the screen, with a 4:3 viewfinder', (tester) async {
    await open(tester, FakeCamera());
    expect(PhotoCamera.inApp, isTrue, reason: 'a stand-in camera is used inside the app');
    final card = tester.getRect(find.descendant(of: find.byType(PhotoCameraSheet), matching: find.byType(Material)).first);
    expect(card.left, PhotoCameraSheet.margin);
    expect(card.right, 402 - PhotoCameraSheet.margin);
    expect(card.bottom, 874 - PhotoCameraSheet.margin);
    expect(card.top, greaterThan(874 * 0.45), reason: 'the upper half of the chat stays in view');
    final finder = tester.getSize(find.descendant(of: find.byType(PhotoCameraSheet), matching: find.byType(AspectRatio)));
    expect(finder.width / finder.height, closeTo(4 / 3, 0.001));
    // The shutter in the middle of the card, whatever is beside it.
    expect(tester.getCenter(find.byKey(const ValueKey('shutter'))).dx, closeTo(201, 0.5));
  });

  testWidgets('stood upright, the viewfinder is 3:4 in a taller card, and stays so for the next photo', (tester) async {
    await open(tester, FakeCamera());
    final finder = find.descendant(of: find.byType(PhotoCameraSheet), matching: find.byType(AspectRatio));
    final before = tester.getSize(finder);
    expect(find.text('4:3'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('turn')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final after = tester.getSize(finder);
    expect(find.text('3:4'), findsOneWidget);
    expect(after.width, before.width, reason: 'as wide as before');
    expect(after.width / after.height, closeTo(3 / 4, 0.001));
    final card = tester.getRect(find.descendant(of: find.byType(PhotoCameraSheet), matching: find.byType(Material)).first);
    expect(card.top, greaterThan(59), reason: 'clear of the status bar');
    expect(card.bottom, 874 - PhotoCameraSheet.margin);

    await tester.tap(find.byKey(const ValueKey('shutter')));
    await flush(tester);
    expect(camera.calls.last, 'capture 0.750 off');
    expect(App.settings.cameraPortrait, isTrue);

    // The next time it opens upright.
    await tester.tap(find.byTooltip('发送'));
    await flush(tester);
    await tester.tap(find.text('open'));
    await flush(tester);
    expect(find.text('3:4'), findsOneWidget);
  });

  testWidgets('the first texture of a launch, numbered 0, is a picture like any other', (tester) async {
    await open(tester, FakeCamera()..texture = 0);
    final sheet = find.byType(PhotoCameraSheet);
    expect(tester.widget<Texture>(find.descendant(of: sheet, matching: find.byType(Texture))).textureId, 0);
    expect(
      find.descendant(of: sheet, matching: find.byIcon(Icons.photo_camera_outlined)),
      findsNothing,
      reason: 'not the stand-in for no picture',
    );
  });

  testWidgets('frames a camera left on their side are turned, and the front camera is a mirror', (tester) async {
    final sideways = FakeCamera()
      ..texture = 7
      ..width = 1440
      ..height = 1080;
    await open(tester, sideways);
    final sheet = find.byType(PhotoCameraSheet);
    expect(tester.widget<RotatedBox>(find.descendant(of: sheet, matching: find.byType(RotatedBox))).quarterTurns, 1);
    // Turned, it fills the viewfinder as an upright frame does: 1080 wide, 1440 tall.
    expect(tester.getSize(find.descendant(of: sheet, matching: find.byType(FittedBox))).aspectRatio, closeTo(4 / 3, 0.001));
    expect(tester.widget<FittedBox>(find.descendant(of: sheet, matching: find.byType(FittedBox))).child, isA<RotatedBox>());
    Finder mirror() => find.descendant(of: sheet, matching: find.byWidgetPredicate((w) => w is Transform && w.transform.storage[0] == -1));
    expect(mirror(), findsNothing, reason: 'the back camera is not a mirror');

    // The camera turns its frames after all: nothing more to turn here.
    sideways.onFrameSize!(1080, 1440);
    await tester.pump();
    expect(find.descendant(of: sheet, matching: find.byType(RotatedBox)), findsNothing);

    await tester.tap(find.byTooltip('切换摄像头'));
    await flush(tester);
    expect(mirror(), findsOneWidget);

    // The front camera's frames lie the other way: turned the other way.
    sideways.onFrameSize!(1440, 1080);
    await tester.pump();
    expect(tester.widget<RotatedBox>(find.descendant(of: sheet, matching: find.byType(RotatedBox))).quarterTurns, 3);
    expect(mirror(), findsOneWidget);
  });

  testWidgets('a photo is taken, taken again, and sent', (tester) async {
    await open(tester, FakeCamera());
    // The flash: off, then automatic.
    await tester.tap(find.byTooltip('闪光灯'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('shutter')));
    await flush(tester);
    expect(camera.calls, ['open', 'capture 1.333 auto']);
    expect(find.text('重拍'), findsOneWidget);
    expect(find.byTooltip('切换摄像头'), findsNothing);
    final first = dir.listSync().single.path;

    await tester.tap(find.text('重拍'));
    await flush(tester);
    expect(File(first).existsSync(), isFalse, reason: 'the photo not wanted is not kept');
    expect(find.byTooltip('切换摄像头'), findsOneWidget);

    // The front camera has no flash: none is asked for.
    await tester.tap(find.byTooltip('切换摄像头'));
    await flush(tester);
    expect(find.byTooltip('闪光灯'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('shutter')));
    await flush(tester);
    expect(camera.calls.last, 'capture 1.333 off');

    await tester.tap(find.byTooltip('发送'));
    await flush(tester);
    expect(closed, isTrue);
    expect(result, isNotNull);
    expect(File(result!).existsSync(), isTrue, reason: 'the photo sent is kept for sending');
    expect(camera.calls.last, 'close');
  });

  testWidgets('pulled down, it closes with nothing taken; a photo not sent is thrown away', (tester) async {
    await open(tester, FakeCamera());
    await tester.tap(find.byKey(const ValueKey('shutter')));
    await flush(tester);
    expect(dir.listSync(), hasLength(1));
    // A short pull, and it comes back.
    await tester.drag(find.byType(AspectRatio), const Offset(0, 40));
    await flush(tester);
    expect(closed, isFalse);
    await tester.drag(find.byType(AspectRatio), const Offset(0, 200));
    await flush(tester);
    expect(closed, isTrue);
    expect(result, isNull);
    expect(dir.listSync(), isEmpty);
    expect(camera.calls.last, 'close');
  });

  testWidgets('without leave to use the camera it says so, and offers the settings', (tester) async {
    await open(tester, FakeCamera(problem: CameraProblem.denied));
    expect(find.text('CCGram 没有相机权限'), findsOneWidget);
    expect(find.text('打开设置'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('shutter')), warnIfMissed: false);
    await flush(tester);
    expect(camera.calls, ['open']);
  });

  test('channels are turned off and on in Discover, and stay so', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = AppSettings(prefs);
    var told = 0;
    settings.addListener(() => told++);
    expect(settings.feedHidden, isEmpty);
    settings.setFeedShown(-1001, false);
    settings.setFeedShown(-1002, false);
    settings.setFeedShown(-1002, false);
    expect(settings.feedHidden, {-1001, -1002});
    expect(told, 2, reason: 'nothing is told when nothing changed');
    settings.setFeedShown(-1001, true);
    expect(AppSettings(prefs).feedHidden, {-1002});
  });
}
