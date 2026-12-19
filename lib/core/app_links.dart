import 'dart:async';

import 'package:flutter/services.dart';

/// Links of CCGram's own scheme, ccg://…, opened from Safari or another app.
/// iOS hands them over natively (AppLinks in AppDelegate.swift).
class AppLinks {
  AppLinks._();

  static const _channel = MethodChannel('ccgram/links');

  /// The link that launched the app can come both ways, "open" and "initial";
  /// the same link twice within this time is taken once.
  static const _sameLinkWithin = Duration(seconds: 3);

  static String? _last;
  static DateTime _lastAt = DateTime(0);

  /// Calls [onLink] for every link from now on, and for the one that launched
  /// the app, if any.
  static Future<void> listen(void Function(Uri link) onLink) async {
    void deliver(Object? raw) {
      if (raw is! String) return;
      final now = DateTime.now();
      if (raw == _last && now.difference(_lastAt) < _sameLinkWithin) return;
      _last = raw;
      _lastAt = now;
      final link = Uri.tryParse(raw);
      if (link != null && link.scheme.toLowerCase() == 'ccg') onLink(link);
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open') deliver(call.arguments);
      return null;
    });
    try {
      deliver(await _channel.invokeMethod<String>('initial'));
    } on MissingPluginException {
      // Tests and platforms without the native side.
    }
  }

  /// The page a link asks for: ccg://some-page → "some-page". Host and path
  /// both count, so ccg:///some-page works as well.
  static String target(Uri link) {
    final parts = [link.host, ...link.pathSegments].where((p) => p.isNotEmpty);
    return parts.join('/').toLowerCase();
  }
}
