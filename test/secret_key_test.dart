import 'dart:convert';

import 'package:ccgram/core/secret_key.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pixels are two bits each, lowest bits first', () {
    // 0b11_10_01_00 → pixels 0, 1, 2, 3 in that order.
    final bytes = List.filled(36, 0)..[0] = 0xE4;
    final key = KeyFingerprint.parse(base64Encode(bytes))!;
    expect(key.pixels.length, 144);
    expect(key.pixels.take(5), [0, 1, 2, 3, 0]);
  });

  test('the last byte fills the last four pixels', () {
    final bytes = List.filled(36, 0)..[35] = 0x1B; // 0b00_01_10_11
    final key = KeyFingerprint.parse(base64Encode(bytes))!;
    expect(key.pixels.sublist(140), [3, 2, 1, 0]);
  });

  test('hex text covers the first 32 bytes, eight per line', () {
    final bytes = [for (var i = 0; i < 36; i++) i * 7 % 256];
    final key = KeyFingerprint.parse(base64Encode(bytes))!;
    expect(key.hexGroups.length, 4);
    expect(key.hexGroups.every((g) => g.length == 8), isTrue);
    expect(key.hexGroups.first, ['00', '07', '0E', '15', '1C', '23', '2A', '31']);
    expect(key.hexGroups.last.last, 'D9'); // byte 31 = 217
  });

  test('a missing or short hash gives nothing', () {
    expect(KeyFingerprint.parse(''), isNull);
    expect(KeyFingerprint.parse(base64Encode(List.filled(20, 1))), isNull);
    expect(KeyFingerprint.parse('not base64!'), isNull);
  });
}
