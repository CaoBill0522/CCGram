// Changing the account's phone number: a code goes to the new number, says
// how it was sent, and once it is entered the account uses the new number.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:ccgram/ui/settings/account_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('phone');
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

  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  testWidgets('a code goes to the new number; entered, the account moves to it', (tester) async {
    final current = session.users.myUser!.s('phone_number');
    await tester.pumpWidget(
      MaterialApp(
        home: ChangePhonePage(session: session, current: current),
      ),
    );
    await flush(tester);
    await tester.enterText(find.byKey(const ValueKey('new-phone')), '+86 139 1111 2222');
    await tester.tap(find.text('下一步'));
    await flush(tester);
    await tester.tap(find.text('发送验证码'));
    await flush(tester);
    expect(find.text('验证码已通过短信发送'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('new-phone-code')), '11111');
    await tester.tap(find.text('确认更换'));
    await flush(tester);
    expect(find.text('验证码不正确'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('new-phone-code')), '12345');
    await tester.tap(find.text('确认更换'));
    await flush(tester);
    expect(session.users.myUser!.s('phone_number'), '8613911112222');
  });

  test('a refusal Telegram gives third-party apps says where to change it', () {
    final text = describeChangePhoneError(TdError(400, 'METHOD_NOT_ALLOWED_FOR_APP'));
    expect(text, contains('官方 App'));
    expect(describeChangePhoneError(TdError(400, 'PHONE_NUMBER_OCCUPIED')), isNot(contains('官方 App')));
  });
}
