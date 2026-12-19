import 'dart:io';

import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/chat_wallpaper_image.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/ui/settings/personalize_pages.dart';
import 'package:ccgram/ui/widgets/glass.dart';
import 'package:ccgram/ui/widgets/td_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('interface_style');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    Extras.instance = Extras(prefs);
    App.settings = AppSettings(prefs);
    session = await Session.startDemo('demo', AppConfig(), App.settings);
    await pumpEventQueue();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// The corner radius every avatar on screen is clipped to.
  Set<BorderRadiusGeometry?> corners(WidgetTester tester) => {
    for (final clip in tester.widgetList<ClipRRect>(find.descendant(of: find.byType(Avatar), matching: find.byType(ClipRRect)))) clip.borderRadius,
  };

  testWidgets('avatars are circles until 圆形头像 in 头像与列表 is turned off, which makes every one a rounded square', (tester) async {
    await tester.pumpWidget(
      ListenableBuilder(
        listenable: App.settings,
        builder: (context, _) => MaterialApp(
          theme: buildTheme(App.settings, Brightness.light),
          home: ListStylePage(session: session),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The preview's three rows, at the chat list's medium size.
    expect(find.byType(Avatar), findsNWidgets(3));
    expect(App.settings.roundAvatars, isTrue, reason: 'what a new install starts with');
    expect(corners(tester), {BorderRadius.circular(27)}, reason: 'half the width: a circle');
    expect(find.text('方形头像的圆角'), findsNothing, reason: 'circles have no corners to set');

    await tester.tap(find.text('圆形头像'));
    await tester.pumpAndSettle();
    expect(App.settings.roundAvatars, isFalse);
    expect(corners(tester), {BorderRadius.circular(54 * AvatarStyle.square)});

    await tester.tap(find.text('圆形头像'));
    await tester.pumpAndSettle();
    expect(App.settings.roundAvatars, isTrue);
    expect(corners(tester), {BorderRadius.circular(27)});

    await tester.tap(find.text('圆形头像'));
    await tester.pumpAndSettle();

    App.settings.avatarCorner = 0.3;
    App.settings.listAvatarSize = 2;
    await tester.pumpAndSettle();
    expect(corners(tester), {BorderRadius.circular(62 * 0.3)}, reason: 'rounder corners, large avatars');
  });

  testWidgets('消息旁显示头像 in 聊天界面 puts avatars beside both messages of the preview', (tester) async {
    // Tall enough for the whole page.
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ListenableBuilder(
        listenable: App.settings,
        builder: (context, _) => MaterialApp(
          theme: buildTheme(App.settings, Brightness.light),
          home: ChatStylePage(session: session),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Avatar), findsNothing);
    await tester.tap(find.text('消息旁显示头像'));
    await tester.pumpAndSettle();
    expect(App.settings.avatarsBeside, isTrue);
    expect(find.byType(Avatar), findsNWidgets(2));
  });

  testWidgets('恢复默认 puts back only its own page’s settings', (tester) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    App.settings
      ..roundAvatars = false
      ..compactList = true
      ..bubbleTail = true;
    await tester.pumpWidget(
      ListenableBuilder(
        listenable: App.settings,
        builder: (context, _) => MaterialApp(
          theme: buildTheme(App.settings, Brightness.light),
          home: ListStylePage(session: session),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(App.settings.roundAvatars, isFalse, reason: 'nothing changes without agreeing');
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复默认').last);
    await tester.pumpAndSettle();
    expect(App.settings.roundAvatars, isTrue);
    expect(App.settings.compactList, isFalse);
    expect(App.settings.bubbleTail, isTrue, reason: 'a setting of 聊天界面, not of this page');
  });

  test('bubble colours chosen in 聊天界面 replace the theme’s', () {
    final light = buildTheme(App.settings, Brightness.light).extension<BubbleColors>()!;
    expect(light.outgoing, BubbleColors.outgoingFill(BubbleColors.wechatGreen, dark: false));
    expect(light.incoming, Colors.white);

    App.settings.outgoingBubble = const Color(0xFF2AABEE);
    App.settings.incomingBubble = const Color(0xFFFFC107);
    final custom = buildTheme(App.settings, Brightness.light).extension<BubbleColors>()!;
    expect(custom.outgoing, BubbleColors.outgoingFill(const Color(0xFF2AABEE), dark: false));
    expect(custom.incoming, BubbleColors.incomingFill(const Color(0xFFFFC107), dark: false));
    expect(custom.incoming.computeLuminance(), greaterThan(0.7), reason: 'a tint dark text still reads on');
    final night = buildTheme(App.settings, Brightness.dark).extension<BubbleColors>()!;
    expect(night.incoming.computeLuminance(), lessThan(0.1));

    App.settings.outgoingBubble = null;
    expect(buildTheme(App.settings, Brightness.light).extension<BubbleColors>()!.outgoing, light.outgoing, reason: 'back to the theme colour');
  });

  test('a chosen background picture is kept as a copy and can be removed', () async {
    await ChatWallpaperImage.init();
    final picked = File('${dir.path}/picked.png')..writeAsBytesSync([1, 2, 3]);
    await ChatWallpaperImage.choose(App.settings, picked.path);
    final first = ChatWallpaperImage.current(App.settings);
    expect(first, isNotNull);
    expect(first!.path, isNot(picked.path));
    expect(App.settings.wallpaper, 3);

    await Future<void>.delayed(const Duration(milliseconds: 2));
    await ChatWallpaperImage.choose(App.settings, picked.path);
    final second = ChatWallpaperImage.current(App.settings)!;
    expect(second.path, isNot(first.path), reason: 'a new name, so the old picture is not shown from cache');
    expect(first.existsSync(), isFalse, reason: 'the old copy is deleted');

    ChatWallpaperImage.remove(App.settings);
    expect(ChatWallpaperImage.current(App.settings), isNull);
    expect(second.existsSync(), isFalse);
    expect(App.settings.wallpaper, 0);
  });

  testWidgets('the tab bar can leave out the tab names', (tester) async {
    Widget bar(bool labels) => MaterialApp(
      home: Scaffold(
        bottomNavigationBar: FloatingTabBar(
          selected: 0,
          onSelected: (_) {},
          labels: labels,
          tabs: const [
            FloatingTab(icon: Icons.chat_bubble_outline, selectedIcon: Icons.chat_bubble, label: '消息'),
            FloatingTab(icon: Icons.person_outline, selectedIcon: Icons.person, label: '我'),
          ],
        ),
      ),
    );
    await tester.pumpWidget(bar(true));
    expect(find.text('消息'), findsOneWidget);
    await tester.pumpWidget(bar(false));
    expect(find.text('消息'), findsNothing);
    expect(find.byIcon(Icons.chat_bubble), findsOneWidget);
  });

  testWidgets('avatars outside the app theme stay rounded squares', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Avatar(session: session, id: 1, title: 'A'),
      ),
    );
    expect(corners(tester), {BorderRadius.circular(48 * AvatarStyle.square)});
  });
}
