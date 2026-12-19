import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Secrets the app needs: Telegram API credentials and the AI API key.
///
/// Telegram's come from the bundled `config.json` (gitignored, see
/// config.example.json), or failing that from `--dart-define`, or are typed in the
/// app. A build handed out (tool/build_android_public.sh) bundles an empty
/// config.json and carries them sealed instead, so they are not lying in the
/// package as plain text. AI keys are never bundled: each user types their own, and it is kept in
/// the iOS Keychain.
class AppConfig extends ChangeNotifier {
  static const _envApiId = int.fromEnvironment('TG_API_ID');
  static const _envApiHash = String.fromEnvironment('TG_API_HASH');

  /// The credentials sealed by tool/build_android_public.sh, and the seed of
  /// what they were mixed with: see [unseal].
  static const _sealed = String.fromEnvironment('CCG_SEALED');
  static const _seed = int.fromEnvironment('CCG_SEED');

  /// "id:hash", mixed byte by byte with a xorshift32 stream from [seed] and
  /// written as hex, back to the two; null when it is not that. Not a lock (the
  /// app must open it, so anyone patient can), only a way to keep them out of
  /// a plain search of the package.
  @visibleForTesting
  static ({int id, String hash})? unseal(String sealed, int seed) {
    if (sealed.isEmpty || sealed.length.isOdd || seed == 0) return null;
    var state = seed & 0xFFFFFFFF;
    final bytes = <int>[];
    for (var i = 0; i < sealed.length; i += 2) {
      final byte = int.tryParse(sealed.substring(i, i + 2), radix: 16);
      if (byte == null) return null;
      state ^= (state << 13) & 0xFFFFFFFF;
      state ^= state >> 17;
      state ^= (state << 5) & 0xFFFFFFFF;
      bytes.add(byte ^ (state & 0xFF));
    }
    final text = String.fromCharCodes(bytes);
    final colon = text.indexOf(':');
    if (colon <= 0) return null;
    final id = int.tryParse(text.substring(0, colon)) ?? 0;
    final hash = text.substring(colon + 1);
    if (id <= 0 || !RegExp(r'^[0-9a-f]{32}$').hasMatch(hash)) return null;
    return (id: id, hash: hash);
  }

  static const _storage = FlutterSecureStorage();

  int apiId = _envApiId;
  String apiHash = _envApiHash;

  /// AI keys typed in the app, by request format (an AiFormat name).
  final Map<String, String> _aiKeys = {};

  bool get hasTelegramApi => apiId != 0 && apiHash.isNotEmpty;

  String aiKeyFor(String format) => _aiKeys[format] ?? '';

  static const _aiFormats = ['openai', 'claude'];

  Future<void> load() async {
    final sealed = unseal(_sealed, _seed);
    if (sealed != null) {
      apiId = sealed.id;
      apiHash = sealed.hash;
    }
    try {
      final j = jsonDecode(await rootBundle.loadString('config.json'));
      if (j is Map) {
        final id = int.tryParse('${j['TG_API_ID'] ?? ''}') ?? 0;
        final hash = '${j['TG_API_HASH'] ?? ''}'.trim();
        if (id != 0 && hash.isNotEmpty) {
          apiId = id;
          apiHash = hash;
        }
      }
    } catch (e) {
      debugPrint('config.json not bundled or unreadable: $e');
    }
    try {
      if (!hasTelegramApi) {
        apiId = int.tryParse(await _storage.read(key: 'tg_api_id') ?? '') ?? 0;
        apiHash = await _storage.read(key: 'tg_api_hash') ?? '';
      }
      for (final format in _aiFormats) {
        final key = await _storage.read(key: 'ai_key.$format') ?? '';
        if (key.isNotEmpty) _aiKeys[format] = key;
      }
    } catch (e) {
      debugPrint('AppConfig.load failed: $e');
    }
  }

  Future<void> saveTelegramApi(int id, String hash) async {
    apiId = id;
    apiHash = hash.trim();
    await _storage.write(key: 'tg_api_id', value: '$id');
    await _storage.write(key: 'tg_api_hash', value: apiHash);
    notifyListeners();
  }

  /// Stores the key the user typed for [format]; an empty one removes it.
  Future<void> saveAiKey(String format, String key) async {
    final trimmed = key.trim();
    if (trimmed == aiKeyFor(format)) return;
    if (trimmed.isEmpty) {
      _aiKeys.remove(format);
      await _storage.delete(key: 'ai_key.$format');
    } else {
      _aiKeys[format] = trimmed;
      await _storage.write(key: 'ai_key.$format', value: trimmed);
    }
    notifyListeners();
  }
}
