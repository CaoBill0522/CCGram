// What Mini Apps may ask of the phone (MiniAppDevice in AppDelegate.swift):
// Face ID or Touch ID, and its motion. Tests and the demo put stand-ins here.
import 'package:flutter/services.dart';

import '../td/td_json.dart';

abstract final class MiniAppDevice {
  static const _channel = MethodChannel('ccgram/mini_app_device');
  static bool _listening = false;

  /// Hears each reading of the sensors started; one listener, the Mini App on screen.
  static void Function(Json reading)? onMotion;

  /// Stand-ins for the phone, in tests.
  static Future<({bool available, String type})> Function()? biometryOverride;
  static Future<bool> Function(String reason)? authenticateOverride;
  static Future<bool> Function(String kind, int intervalMs, bool absolute)? motionOverride;

  static void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'motion') onMotion?.call(Map<String, dynamic>.from(call.arguments as Map));
    });
  }

  /// Whether there is Face ID or Touch ID set up, and which ('face', 'finger').
  static Future<({bool available, String type})> biometry() async {
    final o = biometryOverride;
    if (o != null) return o();
    try {
      final r = await _channel.invokeMapMethod<String, Object?>('biometryInfo');
      return (available: r?['available'] == true, type: '${r?['type'] ?? 'unknown'}');
    } on MissingPluginException {
      return (available: false, type: 'unknown');
    }
  }

  /// Asks for Face ID or Touch ID, saying [reason]; whether it was the owner.
  static Future<bool> authenticate(String reason) async {
    final o = authenticateOverride;
    if (o != null) return o(reason);
    try {
      return await _channel.invokeMethod<bool>('biometryAuth', {'reason': reason}) ?? false;
    } on PlatformException {
      return false;
    }
  }

  /// Starts 'accelerometer', 'gyroscope' or 'orientation' every [intervalMs];
  /// whether the phone has it.
  static Future<bool> startMotion(String kind, int intervalMs, {bool absolute = false}) async {
    final o = motionOverride;
    if (o != null) return o(kind, intervalMs, absolute);
    _listen();
    try {
      return await _channel.invokeMethod<bool>('motionStart', {'kind': kind, 'interval': intervalMs.toDouble(), 'absolute': absolute}) ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<void> stopMotion(String kind) async {
    if (motionOverride != null) return;
    try {
      await _channel.invokeMethod<void>('motionStop', {'kind': kind});
    } on MissingPluginException {
      // Nothing was started.
    }
  }
}
