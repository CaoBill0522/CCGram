import 'package:ccgram/ui/widgets/phone_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    // What iOS answers: the region set in Settings, and the names of regions.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('tdlib_native'), (call) async {
      if (call.method != 'regions') return null;
      return {
        'region': 'CN',
        'names': {
          'CN': ['中国大陆', 'China mainland'],
          'US': ['美国', 'United States'],
          'GB': ['英国', 'United Kingdom'],
        },
      };
    });
  });

  group('PhoneController', () {
    test('a number with "+" picks its country', () {
      final c = PhoneController()..country = 'CN';
      c.value = const TextEditingValue(text: '+447400123456');
      expect(c.country, 'GB');
      expect(c.text, '7400 123456');
      expect(c.fullNumber, '+447400123456');
    });

    test('choosing a country lays the number out again', () {
      final c = PhoneController()..country = 'CN';
      c.text = '2015550123';
      c.country = 'US';
      expect(c.text, '(201) 555-0123');
      expect(c.fullNumber, '+12015550123');
    });

    test('a calling code that is not known is kept as typed', () {
      final c = PhoneController()..country = 'CN';
      c.value = const TextEditingValue(text: '+0');
      expect(c.country, 'CN');
      expect(c.fullNumber, '+0');
    });
  });

  Future<void> show(WidgetTester tester, PhoneController c) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PhoneField(controller: c)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('starts with the region set on the phone', (tester) async {
    final c = PhoneController();
    await show(tester, c);
    expect(c.country, 'CN');
    expect(find.text('🇨🇳'), findsOneWidget);
    expect(find.text('+86'), findsOneWidget);
    expect(find.text('中国大陆'), findsOneWidget);
  });

  testWidgets('a number already being typed keeps its country when the iOS region arrives', (tester) async {
    // Typed under the region guessed from the language (US in tests) before iOS
    // answered with its own region (CN in the mock).
    final c = PhoneController()..text = '2015550123';
    final before = c.country;
    await show(tester, c);
    expect(c.country, before, reason: 'the number is not re-read for another country');
    expect(c.text, '2015550123');
  });

  testWidgets('the flag picks the country and the number follows it', (tester) async {
    final c = PhoneController()..country = 'US';
    await show(tester, c);
    expect(find.text('🇺🇸'), findsOneWidget, reason: 'a chosen country is not replaced by the one on the phone');
    expect(find.text('+1'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '13800138000');
    await tester.tap(find.text('🇺🇸'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '86');
    await tester.pumpAndSettle();
    await tester.tap(find.text('中国大陆'));
    await tester.pumpAndSettle();

    expect(find.text('🇨🇳'), findsOneWidget);
    expect(find.text('+86'), findsOneWidget);
    expect(c.text, '138 0013 8000');
    expect(c.fullNumber, '+8613800138000');
  });
}
