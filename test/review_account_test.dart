// The App Review sign-in: its number opens the built-in demo account, which
// asks for the review code, takes only that one, and closes when signed out.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/review_account.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/dev/demo.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('review');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    Extras.instance = Extras(prefs);
    App.settings = AppSettings(prefs);
    App.ai = AiService(AppConfig(), App.settings);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('the number, typed in any way, and nothing else', () {
    expect(ReviewAccount.matches('+12025550199'), isTrue);
    expect(ReviewAccount.matches('+1 (202) 555-0199'), isTrue);
    expect(ReviewAccount.matches('+8612025550199'), isFalse);
    expect(ReviewAccount.matches('+12025550198'), isFalse);
  });

  testWidgets('asks for the review code, refuses another, signs in with it', (tester) async {
    final session = await tester.runAsync(
      () => Session.startDemo(AccountManager.reviewSlot, AppConfig(), App.settings, backend: DemoBackend(reviewSignIn: true)),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    expect(session!.auth.kind, 'authorizationStateWaitCode');

    final info = session.auth.state.o('code_info');
    expect(info?.s('phone_number'), ReviewAccount.phone, reason: 'the number the code is for');

    // runAsync swallows errors, so the refusal is caught inside it.
    final refused = await tester.runAsync(() async {
      try {
        await session.send('checkAuthenticationCode', {'code': '12345'});
        return null;
      } catch (e) {
        return e;
      }
    });
    expect(refused, isA<TdError>(), reason: 'another code is refused');
    expect(session.auth.kind, 'authorizationStateWaitCode');

    await tester.runAsync(() async {
      await session.send('checkAuthenticationCode', {'code': ReviewAccount.code});
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(session.auth.isReady, isTrue);

    // Signed out: closed, for the app to go back to a real sign-in.
    await tester.runAsync(() async {
      await session.send('logOut');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(session.auth.isClosed, isTrue);
  });
}
