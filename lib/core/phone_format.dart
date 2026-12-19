import 'package:dlibphonenumber/dlibphonenumber.dart';
import 'package:flutter/services.dart';

final _util = PhoneNumberUtil.instance;
final _nonDigit = RegExp(r'\D');

bool _isDigit(String c) => c.codeUnitAt(0) >= 0x30 && c.codeUnitAt(0) <= 0x39;

/// The flag of a two-letter region code, such as 🇨🇳 for "CN".
String flagEmoji(String iso) {
  final code = iso.toUpperCase();
  if (!RegExp(r'^[A-Z]{2}$').hasMatch(code)) return '🏳️';
  return String.fromCharCodes(code.codeUnits.map((c) => 0x1F1E6 + c - 0x41));
}

/// Every region phone numbers are known for, as two-letter codes.
List<String> phoneRegions() => _util.supportedRegions.toList();

/// The calling code of [iso] (86 for "CN"), or 0 if it has none.
int callingCodeOf(String iso) => _util.getCountryCodeForRegion(iso.toUpperCase());

bool isPhoneRegion(String? iso) => iso != null && callingCodeOf(iso) != 0;

/// Splits the digits after a "+" into the calling code and the rest, once enough
/// has been typed to tell the calling code; null until then.
(int, String)? splitCallingCode(String digits) {
  // Calling codes never start one another, so the first that exists is the one.
  for (var len = 1; len <= 3 && len <= digits.length; len++) {
    final code = int.parse(digits.substring(0, len));
    if (isPhoneRegion(_util.getRegionCodeForCountryCode(code))) return (code, digits.substring(len));
  }
  return null;
}

/// The region for [code]: [current] if it already uses that code, else the main one.
String regionForCallingCode(int code, {required String current}) =>
    callingCodeOf(current) == code ? current : _util.getRegionCodeForCountryCode(code);

/// [digits] (a number without its calling code) laid out the way it is written in
/// [iso]: "(201) 555-0123" in the US, "138 0013 8000" in China. Unfinished numbers
/// are laid out as far as they go.
String formatPhone(String iso, String digits) {
  if (digits.isEmpty) return '';
  final code = callingCodeOf(iso);
  if (code == 0) return digits;
  final formatter = _util.getAsYouTypeFormatter(iso.toUpperCase());
  var out = '';
  if (code == 1) {
    // North America puts the area code in brackets, which only its national format does.
    for (final d in digits.split('')) {
      out = formatter.inputDigit(d);
    }
  } else {
    // Elsewhere the national format wants the trunk prefix (the leading 0) typed
    // first, and the international one does not, so use that and drop the "+code".
    for (final c in '+$code$digits'.split('')) {
      out = formatter.inputDigit(c);
    }
    out = _dropCallingCode(out, '$code');
  }
  out = out.trim();
  return out.replaceAll(_nonDigit, '') == digits ? out : digits;
}

String _dropCallingCode(String s, String code) {
  var i = s.startsWith('+') ? 1 : 0;
  var seen = 0;
  while (i < s.length && seen < code.length) {
    if (_isDigit(s[i])) seen++;
    i++;
  }
  while (i < s.length && !_isDigit(s[i]) && s[i] != '(') {
    i++;
  }
  return s.substring(i);
}

/// A typical mobile number of [iso], laid out, for a hint.
String examplePhone(String iso) {
  final n = _util.getExampleNumberForType(regionCode: iso.toUpperCase(), type: PhoneNumberType.mobile) ?? _util.getExampleNumber(iso.toUpperCase());
  return n == null ? '' : formatPhone(iso, _util.getNationalSignificantNumber(n));
}

/// Lays out a phone number (without its calling code) as it is typed, for the
/// region [region] returns. A number starting with "+" is left alone, so the page
/// can take its calling code.
class PhoneInputFormatter extends TextInputFormatter {
  PhoneInputFormatter(this.region);

  final String Function() region;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final text = newValue.text;
    if (text.trimLeft().startsWith('+')) {
      final kept = '+${text.replaceAll(_nonDigit, '')}';
      return TextEditingValue(text: kept, selection: TextSelection.collapsed(offset: kept.length));
    }
    var digits = text.replaceAll(_nonDigit, '');
    final end = newValue.selection.isValid ? newValue.selection.end.clamp(0, text.length) : text.length;
    var cursor = text.substring(0, end).replaceAll(_nonDigit, '').length;
    // Deleting a space or bracket alone would change nothing; delete the digit before it.
    if (digits == oldValue.text.replaceAll(_nonDigit, '') && text.length < oldValue.text.length && cursor > 0) {
      digits = digits.substring(0, cursor - 1) + digits.substring(cursor);
      cursor--;
    }
    final formatted = formatPhone(region(), digits);
    var offset = 0;
    for (var seen = 0; offset < formatted.length && seen < cursor; offset++) {
      if (_isDigit(formatted[offset])) seen++;
    }
    return TextEditingValue(text: formatted, selection: TextSelection.collapsed(offset: offset));
  }
}
