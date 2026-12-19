// Paying a bot by card (银行卡付款): the card goes to the provider for a token,
// the address to the bot, a delivery and a tip are picked, the terms accepted;
// paid, the chat says so and keeps the receipt.
import 'dart:io';

import 'package:ccgram/ai/ai_service.dart';
import 'package:ccgram/app.dart';
import 'package:ccgram/core/app_config.dart';
import 'package:ccgram/core/extras.dart';
import 'package:ccgram/core/payments.dart';
import 'package:ccgram/core/session.dart';
import 'package:ccgram/core/settings.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:ccgram/ui/home/chat_list.dart';
import 'package:ccgram/ui/payments/checkout_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Session session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('pay');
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

  /// 咖啡小馆, whose coffee beans are paid by card (a test invoice).
  const coffee = 1010;

  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> start(WidgetTester tester) async {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(App.settings, Brightness.light),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(onPressed: () => openChat(context, session, coffee), child: const Text('open')),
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

  test('card numbers: brand, check digit and grouping', () {
    expect(CardBrand.of('4242'), CardBrand.visa);
    expect(CardBrand.of('5555'), CardBrand.mastercard);
    expect(CardBrand.of('2221'), CardBrand.mastercard);
    expect(CardBrand.of('3782'), CardBrand.amex);
    expect(CardBrand.of('6212'), CardBrand.unionPay);
    expect(cardNumberValid('4242424242424242'), isTrue);
    expect(cardNumberValid('4242424242424241'), isFalse);
    expect(formatCardNumber('4242424242424242'), '4242 4242 4242 4242');
    expect(formatCardNumber('378282246310005'), '3782 822463 10005');
    expect(const CardDetails(number: '4242424242424242', month: 12, year: 2030, cvc: '123').title, 'Visa *4242');
  });

  testWidgets('pays by card: token, address, delivery, tip and terms; then the receipt', (tester) async {
    await start(tester);
    await tester.tap(find.text('支付 ¥88.00'));
    await flush(tester);
    expect(find.byType(CheckoutPage), findsOneWidget);
    expect(find.text('这是测试账单，不会真的扣款。'), findsOneWidget);
    FilledButton pay() => tester.widget<FilledButton>(find.ancestor(of: find.textContaining('支付 '), matching: find.byType(FilledButton)));
    expect(pay().onPressed, isNull, reason: 'nothing chosen yet');

    // A declined card, then a good one.
    await tester.tap(find.text('付款方式'));
    await flush(tester);
    await tester.tap(find.text('新银行卡'));
    await flush(tester);
    await tester.enterText(find.byKey(const ValueKey('card-number')), '4000000000000002');
    await tester.enterText(find.byKey(const ValueKey('card-expiry')), '1230');
    await tester.enterText(find.byKey(const ValueKey('card-cvc')), '123');
    await tester.tap(find.text('完成'));
    await flush(tester);
    expect(find.text('Your card was declined.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('card-number')), '4242424242424241');
    await tester.tap(find.text('完成'));
    await flush(tester);
    expect(find.text('卡号不正确'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('card-number')), '4242424242424242');
    expect(find.text('4242 4242 4242 4242'), findsOneWidget);
    await tester.tap(find.text('完成'));
    await flush(tester);
    expect(find.text('Visa *4242'), findsOneWidget);

    // Where it goes: the bot turns down a bad postcode.
    await tester.tap(find.text('收货信息'));
    await flush(tester);
    Future<void> type(String label, String text) async {
      await tester.enterText(find.widgetWithText(TextField, label), text);
    }

    await type('姓名', '张三');
    await type('电话', '+8613800000000');
    await type('城市', '上海');
    await type('地址', '南京西路 1 号');
    await type('邮政编码', '2000');
    await tester.tap(find.text('国家或地区'));
    await flush(tester);
    await tester.tap(find.text('中国'));
    await flush(tester);
    await tester.tap(find.text('完成'));
    await flush(tester);
    expect(find.byType(OrderInfoPage), findsOneWidget, reason: 'turned down: it stays, saying why');
    expect(find.textContaining('邮政编码'), findsWidgets);
    await type('邮政编码', '200040');
    await tester.tap(find.text('完成'));
    await flush(tester);
    await tester.tap(find.text('配送方式'));
    await flush(tester);
    await tester.tap(find.text('顺丰次日达'));
    await flush(tester);

    await tester.tap(find.text('10.00 CNY'));
    await tester.pump();
    expect(pay().onPressed, isNull, reason: 'the terms are not accepted yet');
    await tester.scrollUntilVisible(find.text('我已阅读并同意服务条款'), 200);
    await tester.tap(find.text('我已阅读并同意服务条款'));
    await tester.pump();
    expect(find.text('支付 116.00 CNY'), findsOneWidget, reason: '88 + 18 delivery + 10 tip');

    await tester.tap(find.text('支付 116.00 CNY'));
    await flush(tester);
    expect(find.text('支付 116.00 CNY？'), findsOneWidget);
    await tester.tap(find.text('支付').last);
    await flush(tester);
    expect(find.byType(CheckoutPage), findsNothing);
    expect(find.text('你向 咖啡小馆 支付了 116.00 CNY'), findsOneWidget);
    expect(find.textContaining('已付款'), findsOneWidget, reason: 'the invoice is marked paid');

    // Once the note that it went through is gone, the receipt.
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('你向 咖啡小馆 支付了 116.00 CNY'));
    await flush(tester);
    expect(find.text('收据'), findsOneWidget);
    expect(find.text('Visa *4242'), findsOneWidget);
    expect(find.text('顺丰次日达'), findsOneWidget);
    expect(find.text('张三'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a saved card, and the saved address, are offered; the card needs the two-step password', (tester) async {
    // An earlier purchase kept the card and the address.
    await tester.runAsync(() async {
      await session.send('setPassword', {'old_password': '', 'new_password': 'Demo-123', 'new_hint': '', 'set_recovery_email_address': false});
      final invoice = (await session.send('getChatHistory', {
        'chat_id': coffee,
        'from_message_id': 0,
        'offset': 0,
        'limit': 20,
        'only_local': false,
      })).l('messages').firstWhere((m) => m.o('content')?.type == 'messageInvoice');
      final input = {'@type': 'inputInvoiceMessage', 'chat_id': coffee, 'message_id': invoice['id']};
      await session.send('validateOrderInfo', {
        'input_invoice': input,
        'allow_save': true,
        'order_info': {
          '@type': 'orderInfo',
          'name': '李四',
          'phone_number': '+8613900000000',
          'email_address': '',
          'shipping_address': {
            '@type': 'address',
            'country_code': 'CN',
            'state': '',
            'city': '杭州',
            'street_line1': '文三路 9 号',
            'street_line2': '',
            'postal_code': '310000',
          },
        },
      });
      await session.send('sendPaymentForm', {
        'input_invoice': input,
        'payment_form_id': '7002',
        'order_info_id': '',
        'shipping_option_id': 'standard',
        'credentials': {'@type': 'inputCredentialsNew', 'data': '{"type":"card","id":"tok_demo_4444"}', 'allow_save': true},
        'tip_amount': 0,
      });
    });
    await start(tester);
    await tester.tap(find.text('支付 ¥88.00'));
    await flush(tester);
    expect(find.text('Visa *4444'), findsOneWidget, reason: 'the saved card is chosen');
    expect(find.textContaining('李四'), findsOneWidget, reason: 'the saved address is filled in');
    await tester.tap(find.text('配送方式'));
    await flush(tester);
    await tester.tap(find.text('普通快递'));
    await flush(tester);
    await tester.scrollUntilVisible(find.text('我已阅读并同意服务条款'), 200);
    await tester.tap(find.text('我已阅读并同意服务条款'));
    await tester.pump();
    await tester.tap(find.text('支付 96.00 CNY'));
    await flush(tester);
    await tester.tap(find.text('支付').last);
    await flush(tester);
    expect(find.text('使用保存的银行卡需要先验证两步验证密码。'), findsOneWidget);
    await close(tester);
  });
}
