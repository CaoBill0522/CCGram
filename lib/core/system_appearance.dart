import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Tells the system which appearance was chosen in 外观 (浅色, 深色 or 跟随系统),
/// so what it draws for the app follows the app rather than the phone: on iOS
/// the file and photo pickers, the camera, the share sheet and alerts (AppAppearance
/// in AppDelegate.swift); on Android 12 and later also the launch screen
/// (MainActivity.kt).
class SystemAppearance {
  SystemAppearance._();

  static const _channel = MethodChannel('ccgram/appearance');
  static ThemeMode? _sent;

  static Future<void> follow(ThemeMode mode) async {
    if (mode == _sent) return;
    _sent = mode;
    try {
      await _channel.invokeMethod<void>('set', mode.name);
    } on MissingPluginException {
      // Tests, and Android before 12.
    } on PlatformException {
      // Nothing to do: the system keeps the phone's appearance.
    }
  }
}
