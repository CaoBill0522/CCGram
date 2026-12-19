// Mini Apps (小程序): opened from a button under a message, the bot's keyboard,
// its menu button or a link; what the app asks for answered (buttons, popups,
// paying in Stars, data back to the bot, storage); and the bot's keyboard.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/mini_app_device.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:ccgram/ui/chat/chat_page.dart';
import 'package:ccgram/ui/chat/message_bubble.dart';
import 'package:ccgram/ui/chat/reply_keyboard.dart';
import 'package:ccgram/ui/mini_apps/mini_app_page.dart';
import 'package:ccgram/ui/mini_apps/mini_app_view.dart';
import 'package:ccgram/ui/mini_apps/mini_apps.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stands in for the web view: records what the page tells the app, and
/// posts what an app would.
class FakeMiniApp implements MiniAppView {
  late MiniAppViewConfig config;
  final posted = <(String, Map<String, Object?>?)>[];
  int reloads = 0;

  /// The app posts [type] (TelegramWebviewProxy.postEvent).
  void send(String type, [Json data = const {}]) => config.onEvent(type, data);

  /// What the page last told the app of [type]; null if never.
  Map<String, Object?>? last(String type) => posted.where((p) => p.$1 == type).lastOrNull?.$2;

  bool told(String type) => posted.any((p) => p.$1 == type);

  @override
  void post(String type, [Map<String, Object?>? data]) => posted.add((type, data));

  @override
  void reload() => reloads++;

  @override
  void setBackground(Color color) {}

  @override
  void hideKeyboard() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;
  late FakeMiniApp app;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('miniapps');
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
    app = FakeMiniApp();
    MiniAppWebView.builder = (config) {
      app = FakeMiniApp()..config = config;
      config.onCreated(app);
      return const ColoredBox(color: Colors.white);
    };
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// In the demo: 咖啡小馆, a bot with a menu button, a keyboard and Mini Apps.
  const coffee = 1010, bot = 10;

  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> show(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(App.settings, Brightness.light), home: page));
    await flush(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  /// The messages of the chat on screen, newest first.
  List<Json> messages(WidgetTester tester) => [for (final b in tester.widgetList<MessageBubble>(find.byType(MessageBubble))) b.message];

  testWidgets('a button under a message opens the app, asked once; its main button, a payment in Stars, closing', (tester) async {
    await show(tester, ChatPage(session: session, chatId: coffee));
    await tester.tap(find.text('☕ 打开菜单'));
    await flush(tester);
    expect(find.text('打开 咖啡小馆 的小程序？'), findsOneWidget);
    await tester.tap(find.text('打开'));
    await flush(tester);
    expect(find.byType(MiniAppPage), findsOneWidget);
    expect(app.config.url, endsWith('#mode=inline'));

    // The theme and the size the app asks for.
    app.send('web_app_request_theme');
    app.send('web_app_request_viewport');
    app.send('web_app_ready');
    await tester.pump();
    expect(app.last('theme_changed')!['theme_params'], containsPair('bg_color', '#ffffff'));
    expect(app.last('viewport_changed')!['height'], greaterThan(500));

    app.send('web_app_setup_main_button', {'is_visible': true, 'is_active': true, 'text': '⭐ 付款（1 件）'});
    await tester.pump();
    await tester.tap(find.text('⭐ 付款（1 件）'));
    expect(app.told('main_button_pressed'), isTrue);

    app.send('web_app_open_invoice', {'slug': 'coffee'});
    await flush(tester);
    expect(find.text('燕麦拿铁'), findsOneWidget);
    await tester.tap(find.text('支付 25 颗星星'));
    await flush(tester);
    expect(app.last('invoice_closed'), {'slug': 'coffee', 'status': 'paid'});

    app.send('web_app_close');
    await flush(tester);
    expect(find.byType(MiniAppPage), findsNothing);

    // The second time, no asking.
    await tester.tap(find.text('☕ 打开菜单'));
    await flush(tester);
    expect(find.byType(MiniAppPage), findsOneWidget);
    await close(tester);
  });

  testWidgets('the bot’s keyboard: a text button sends its text; its app sends data back to the bot', (tester) async {
    Extras.instance.allowMiniApp(bot);
    await show(tester, ChatPage(session: session, chatId: coffee));
    // A bot's keyboard comes up in the phone keyboard's place, with the bot's hint.
    expect(tester.getRect(find.byType(ReplyKeyboardPanel)).height, greaterThan(100), reason: 'as tall as its two rows');
    expect(find.text('今日推荐'), findsOneWidget);
    expect(find.text('想喝点什么？'), findsOneWidget);
    await tester.tap(find.text('今日推荐'));
    await flush(tester);
    expect(messages(tester).first.o('content')?.o('text')?.s('text'), '今日推荐');

    await tester.tap(find.text('🛒 下单'));
    await flush(tester);
    expect(app.config.url, endsWith('#mode=keyboard'));
    app.send('web_app_data_send', {'data': '{"items":["美式"]}'});
    await flush(tester);
    expect(find.byType(MiniAppPage), findsNothing);
    expect(messages(tester).first.o('content')?.o('text')?.s('text'), '收到订单：美式，稍等片刻 ☕');
    expect(find.text('已通过「🛒 下单」把数据发给机器人'), findsOneWidget);

    // The keyboard goes and comes back from the button beside the message box.
    await tester.tap(find.byTooltip('键盘'));
    await flush(tester);
    // No phone keyboard in tests: the panel waits for one, then folds away.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    // The sent message says it too: only the keyboard's button counts.
    final button = find.descendant(of: find.byType(ReplyKeyboardPanel), matching: find.text('今日推荐'));
    expect(button, findsNothing);
    await tester.tap(find.byTooltip('机器人键盘'));
    await flush(tester);
    expect(button, findsOneWidget);
    await close(tester);
  });

  testWidgets('the menu button opens the app; popups, the back button and closing that asks first', (tester) async {
    Extras.instance.allowMiniApp(bot);
    await show(tester, ChatPage(session: session, chatId: coffee));
    await tester.tap(find.text('菜单'));
    await flush(tester);
    expect(find.byType(MiniAppPage), findsOneWidget);

    app.send('web_app_open_popup', {
      'title': '清空购物车',
      'message': '确定把购物车清空吗？',
      'buttons': [
        {'id': 'yes', 'type': 'destructive', 'text': '清空'},
        {'id': 'no', 'type': 'cancel'},
      ],
    });
    await flush(tester);
    expect(find.text('确定把购物车清空吗？'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    await tester.tap(find.text('清空'));
    await flush(tester);
    expect(app.last('popup_closed'), {'button_id': 'yes'});

    app.send('web_app_setup_back_button', {'is_visible': true});
    await tester.pump();
    await tester.tap(find.byTooltip('返回'));
    expect(app.told('back_button_pressed'), isTrue);
    app.send('web_app_setup_back_button', {'is_visible': false});

    app.send('web_app_setup_closing_behavior', {'need_confirmation': true});
    await tester.pump();
    await tester.tap(find.byTooltip('关闭'));
    await flush(tester);
    expect(find.text('关闭小程序？'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '关闭'));
    await flush(tester);
    expect(find.byType(MiniAppPage), findsNothing);
    await close(tester);
  });

  testWidgets('a t.me link to an app asks first, naming it; storage on the device, custom requests, "@bot query" back in the chat', (tester) async {
    Extras.instance.allowMiniApp(bot);
    String? inInput;
    await show(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => openMiniAppLink(context, session, 'https://t.me/coffee_shop_bot/menu', onInlineQuery: (text) => inInput = text),
              child: const Text('link'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('link'));
    await flush(tester);
    expect(find.text('打开「咖啡小馆菜单」？'), findsOneWidget);
    await tester.tap(find.text('打开'));
    await flush(tester);
    expect(find.text('咖啡小馆菜单'), findsOneWidget, reason: 'the app’s own name over it');

    app.send('web_app_device_storage_save_key', {'req_id': '1', 'key': 'cart', 'value': '美式'});
    app.send('web_app_device_storage_get_key', {'req_id': '2', 'key': 'cart'});
    expect(app.last('device_storage_key_received'), {'req_id': '2', 'value': '美式'});
    expect(Extras.instance.miniAppStorage(bot), {'cart': '美式'});

    app.send('web_app_invoke_custom_method', {'req_id': '3', 'method': 'getStatus', 'params': <String, Object?>{}});
    await flush(tester);
    expect(app.last('custom_method_invoked'), {
      'req_id': '3',
      'result': {'method': 'getStatus', 'ok': true},
    });

    app.send('web_app_switch_inline_query', {'query': '拿铁', 'chat_types': <String>[]});
    await flush(tester);
    expect(find.byType(MiniAppPage), findsNothing);
    expect(inInput, '@coffee_shop_bot 拿铁');
    await close(tester);
  });

  testWidgets('Face ID for the app once allowed, with a token kept in the Keychain; the phone’s motion; emoji status needs Premium', (tester) async {
    // The Keychain, kept in memory.
    final keychain = <String, String>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async {
        final args = Map<String, Object?>.from(call.arguments as Map);
        final key = '${args['key']}';
        switch (call.method) {
          case 'write':
            keychain[key] = '${args['value']}';
          case 'read':
            return keychain[key];
          case 'delete':
            keychain.remove(key);
          case 'readAll':
            return keychain;
        }
        return null;
      },
    );
    var faceIdAsked = 0;
    MiniAppDevice.biometryOverride = () async => (available: true, type: 'face');
    MiniAppDevice.authenticateOverride = (reason) async {
      faceIdAsked++;
      return true;
    };
    final started = <String>[];
    MiniAppDevice.motionOverride = (kind, interval, absolute) async {
      started.add('$kind@$interval');
      return kind != 'gyroscope';
    };
    addTearDown(() {
      MiniAppDevice.biometryOverride = null;
      MiniAppDevice.authenticateOverride = null;
      MiniAppDevice.motionOverride = null;
    });

    Extras.instance.allowMiniApp(bot);
    await show(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(onPressed: () => openMiniAppLink(context, session, 'https://t.me/coffee_shop_bot/menu'), child: const Text('link')),
          ),
        ),
      ),
    );
    await tester.tap(find.text('link'));
    await flush(tester);
    await tester.tap(find.text('打开'));
    await flush(tester);

    app.send('web_app_biometry_get_info');
    await flush(tester);
    expect(app.last('biometry_info_received'), containsPair('access_requested', false));
    expect(app.last('biometry_info_received'), containsPair('type', 'face'));

    app.send('web_app_biometry_request_access', {'reason': '用 Face ID 确认付款'});
    await flush(tester);
    expect(find.text('用 Face ID 确认付款'), findsOneWidget);
    await tester.tap(find.text('允许'));
    await flush(tester);
    expect(app.last('biometry_info_received'), containsPair('access_granted', true));

    app.send('web_app_biometry_update_token', {'token': 'secret-1', 'reason': ''});
    await flush(tester);
    expect(app.last('biometry_token_updated'), {'status': 'updated'});
    app.send('web_app_biometry_request_auth', {'reason': ''});
    await flush(tester);
    expect(app.last('biometry_auth_requested'), {'status': 'authorized', 'token': 'secret-1'});
    expect(faceIdAsked, 2);

    app.send('web_app_start_accelerometer', {'refresh_rate': 50});
    app.send('web_app_start_gyroscope', {'refresh_rate': 50});
    await flush(tester);
    expect(app.told('accelerometer_started'), isTrue);
    expect(app.last('gyroscope_failed'), {'error': 'UNSUPPORTED'}, reason: 'no gyroscope here');
    MiniAppDevice.onMotion!({'kind': 'accelerometer', 'x': 0.1, 'y': 9.8, 'z': 0.2});
    expect(app.last('accelerometer_changed'), {'x': 0.1, 'y': 9.8, 'z': 0.2});
    app.send('web_app_stop_accelerometer');
    await flush(tester);
    expect(app.told('accelerometer_stopped'), isTrue);
    expect(started, ['accelerometer@50', 'gyroscope@50']);

    app.send('web_app_set_emoji_status', {'custom_emoji_id': '5001', 'duration': 3600});
    await flush(tester);
    expect(app.last('emoji_status_failed'), {'error': 'USER_DECLINED'});
    expect(find.text('表情状态需要 Telegram Premium'), findsOneWidget);
    await close(tester);
  });

  testWidgets('the attachment menu’s apps show under More and open in that chat', (tester) async {
    Extras.instance.allowMiniApp(bot);
    await show(tester, ChatPage(session: session, chatId: 1002));
    await tester.tap(find.byTooltip('更多'));
    await flush(tester);
    final item = find.descendant(of: find.byType(GridView), matching: find.text('咖啡小馆'));
    await tester.scrollUntilVisible(
      item,
      60,
      scrollable: find.descendant(of: find.byType(GridView), matching: find.byType(Scrollable)),
    );
    await tester.tap(item);
    await flush(tester);
    expect(find.byType(MiniAppPage), findsOneWidget);
    expect(app.config.url, endsWith('#mode=inline'));
    await close(tester);
  });
}
