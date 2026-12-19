import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'auto_download.dart';

/// Small things the app remembers on this device that are not settings the user
/// sees as such: what was agreed to, what downloads by itself.
class Extras {
  Extras(this._prefs);

  static late Extras instance;

  final SharedPreferences _prefs;

  /// Bots whose Mini Apps the user agreed to open; TDLib wants that asked once per bot.
  bool miniAppAllowed(int botId) => (_prefs.getStringList('x.miniApps') ?? const []).contains('$botId');
  void allowMiniApp(int botId) => _prefs.setStringList('x.miniApps', {...?_prefs.getStringList('x.miniApps'), '$botId'}.toList());

  /// Whether a bot's Mini Apps may know where the phone is; null until asked.
  bool? miniAppLocation(int botId) => _prefs.getBool('x.miniAppLocation.$botId');
  void setMiniAppLocation(int botId, bool allowed) => _prefs.setBool('x.miniAppLocation.$botId', allowed);

  /// What downloads by itself on mobile data, and on Wi-Fi.
  AutoDownloadRules get autoDownloadMobile => AutoDownloadRules.fromJson(_json('x.autoDownloadMobile'), AutoDownloadRules.mobileDefault);
  set autoDownloadMobile(AutoDownloadRules r) => _prefs.setString('x.autoDownloadMobile', jsonEncode(r.toJson()));
  AutoDownloadRules get autoDownloadWifi => AutoDownloadRules.fromJson(_json('x.autoDownloadWifi'), AutoDownloadRules.wifiDefault);
  set autoDownloadWifi(AutoDownloadRules r) => _prefs.setString('x.autoDownloadWifi', jsonEncode(r.toJson()));

  Map<String, dynamic>? _json(String key) {
    try {
      final raw = _prefs.getString(key);
      return raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// Saved Messages seen as one chat rather than by the chats they came from.
  bool get savedAsOneChat => _prefs.getBool('x.savedAsOneChat') ?? false;
  set savedAsOneChat(bool v) => _prefs.setBool('x.savedAsOneChat', v);

  /// Whether a bot's Mini Apps may ask for Face ID; null until asked.
  bool? miniAppBiometry(int botId) => _prefs.getBool('x.miniAppBiometry.$botId');
  void setMiniAppBiometry(int botId, bool allowed) => _prefs.setBool('x.miniAppBiometry.$botId', allowed);

  /// What a bot's Mini Apps keep on this device (Telegram.WebApp.DeviceStorage).
  Map<String, String> miniAppStorage(int botId) {
    try {
      final raw = jsonDecode(_prefs.getString('x.miniAppStore.$botId') ?? '{}');
      return {for (final e in (raw as Map<String, dynamic>).entries) e.key: '${e.value}'};
    } catch (_) {
      return {};
    }
  }

  void setMiniAppStorage(int botId, Map<String, String> values) =>
      values.isEmpty ? _prefs.remove('x.miniAppStore.$botId') : _prefs.setString('x.miniAppStore.$botId', jsonEncode(values));
}
