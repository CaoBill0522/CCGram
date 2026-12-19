import 'dart:convert';
import 'dart:typed_data';

/// The picture and hex text two people compare to make sure a secret chat is not
/// being intercepted. Both come from the chat's key hash; if they match on both
/// devices, both hold the same key.
class KeyFingerprint {
  KeyFingerprint._(this.pixels, this.hexGroups);

  /// Side of the square picture, in pixels.
  static const side = 12;

  /// ARGB colours of the picture, as Telegram defines them.
  static const colors = [0xFFFFFFFF, 0xFFD5E6F3, 0xFF2D5775, 0xFF2F99C9];

  /// [side] × [side] indexes into [colors], left to right, top to bottom.
  final List<int> pixels;

  /// The first 32 bytes as two-digit hex numbers, eight per line.
  final List<List<String>> hexGroups;

  /// Parses the `key_hash` of a `secretChat` (36 bytes, base64 in TDLib's JSON).
  /// Returns null when the hash is missing or too short, as it is before the chat
  /// is established.
  static KeyFingerprint? parse(String keyHashBase64) {
    final Uint8List bytes;
    try {
      bytes = base64Decode(keyHashBase64);
    } on FormatException {
      return null;
    }
    if (bytes.length < side * side ~/ 4) return null;
    final pixels = [
      // Two bits per pixel, lowest bits of each byte first.
      for (var i = 0; i < side * side; i++) (bytes[i ~/ 4] >> (2 * (i % 4))) & 3,
    ];
    final hex = [for (final b in bytes.take(32)) b.toRadixString(16).padLeft(2, '0').toUpperCase()];
    return KeyFingerprint._(pixels, [for (var i = 0; i < hex.length; i += 8) hex.sublist(i, i + 8 > hex.length ? hex.length : i + 8)]);
  }
}
