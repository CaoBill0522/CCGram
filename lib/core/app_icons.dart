import 'dart:io';

import 'package:flutter/services.dart';

/// The home screen icons CCGram can wear (CCGram 特性 → 主题与图标). iOS only: each is
/// an icon set in the asset catalog, made by tool/make_app_icons.dart, with a
/// preview in assets/brand/icons/.
class AppIcons {
  AppIcons._();

  static const _channel = MethodChannel('ccgram/app_icon');

  static bool get supported => Platform.isIOS;

  /// The alternates' names as iOS knows them; null is the main icon, which follows
  /// light and dark mode.
  static const all = <String?>[null, 'AppIcon-Dark', 'AppIcon-Mono', 'AppIcon-Green', 'AppIcon-Blue'];

  static String preview(String? name) => 'assets/brand/icons/${name == null ? 'default' : name.substring('AppIcon-'.length).toLowerCase()}.png';

  /// The icon in use.
  static Future<String?> current() async {
    try {
      return await _channel.invokeMethod<String>('get');
    } on MissingPluginException {
      return null;
    }
  }

  /// Puts [name] on the home screen. iOS tells the user it changed.
  static Future<void> use(String? name) => _channel.invokeMethod<void>('set', name);
}
