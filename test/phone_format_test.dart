import 'package:ccgram/core/phone_format.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('formatPhone', () {
    test('lays numbers out the local way', () {
      expect(formatPhone('US', '2015550123'), '(201) 555-0123');
      expect(formatPhone('CA', '5062345678'), '(506) 234-5678');
      expect(formatPhone('CN', '13800138000'), '138 0013 8000');
      expect(formatPhone('HK', '51234567'), '5123 4567');
      expect(formatPhone('TW', '912345678'), '912 345 678');
      expect(formatPhone('JP', '9012345678'), '90-1234-5678');
      expect(formatPhone('GB', '7400123456'), '7400 123456');
      expect(formatPhone('RU', '9123456789'), '912 345-67-89');
    });

    test('unfinished numbers are laid out as far as they go', () {
      expect(formatPhone('CN', '138'), '138');
      expect(formatPhone('CN', '1380'), '138 0');
      expect(formatPhone('CN', '13800138'), '138 0013 8');
      expect(formatPhone('US', '20155501'), '(201) 555-01');
    });

    test('never loses or adds a digit', () {
      for (final iso in phoneRegions()) {
        for (final digits in ['1', '12345', '123456789012', '98765432109876543']) {
          expect(formatPhone(iso, digits).replaceAll(RegExp(r'\D'), ''), digits, reason: '$iso $digits');
        }
      }
    });

    test('nothing typed is nothing shown', () => expect(formatPhone('CN', ''), ''));
  });

  test('calling codes', () {
    expect(callingCodeOf('CN'), 86);
    expect(callingCodeOf('us'), 1);
    expect(isPhoneRegion('ZZ'), isFalse);
    expect(splitCallingCode('8613800138000'), (86, '13800138000'));
    expect(splitCallingCode('12015550123'), (1, '2015550123'));
    expect(splitCallingCode('44'), (44, ''));
    expect(splitCallingCode('4'), isNull, reason: 'no calling code is just 4');
    expect(regionForCallingCode(1, current: 'CA'), 'CA');
    expect(regionForCallingCode(1, current: 'CN'), 'US');
    expect(regionForCallingCode(7, current: 'CN'), 'RU');
  });

  test('flags', () {
    expect(flagEmoji('CN'), '🇨🇳');
    expect(flagEmoji('us'), '🇺🇸');
  });

  group('typing', () {
    final f = PhoneInputFormatter(() => 'CN');
    TextEditingValue at(String text, [int? cursor]) => TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: cursor ?? text.length),
    );

    test('spaces appear as digits are typed', () {
      var v = at('');
      for (final d in '13800138000'.split('')) {
        v = f.formatEditUpdate(v, at(v.text + d));
      }
      expect(v.text, '138 0013 8000');
      expect(v.selection.baseOffset, v.text.length);
    });

    test('deleting a space deletes the digit before it', () {
      final v = f.formatEditUpdate(at('138 0013'), at('1380013', 3));
      expect(v.text, '130 013');
      expect(v.selection.baseOffset, 2);
    });

    test('the cursor stays after the same digit when typing in the middle', () {
      // "138 0013 800", typing 9 after "138".
      final v = f.formatEditUpdate(at('138 0013 800', 3), at('1389 0013 800', 4));
      expect(v.text, '138 9001 3800');
      expect(v.selection.baseOffset, 5);
    });

    test('a pasted number with "+" is kept for the page to read', () {
      final v = f.formatEditUpdate(at(''), at('+1 (201) 555-0123'));
      expect(v.text, '+12015550123');
    });
  });
}
