// The feel of pulling the stories out, like drawing a slingshot (PullHaptics
// in AppDelegate.swift): a fine, light buzz that tightens as the list is
// pulled, and one light knock when it is drawn far enough.
import 'package:flutter/services.dart';

abstract final class PullHaptics {
  static const _channel = MethodChannel('ccgram/pull_haptics');

  /// Hears what would be played instead of the phone, in tests.
  static void Function(String method, double? tension)? override;

  static void _send(String method, [double? tension]) {
    final o = override;
    if (o != null) {
      o(method, tension);
      return;
    }
    _channel.invokeMethod<void>(method, tension).catchError((Object _) {
      // Not on an iPhone: the knock as the system has it, and no buzz.
      if (method == 'knock') HapticFeedback.lightImpact();
    });
  }

  /// Starts the buzz, [tension] taut (0 slack, 1 drawn all the way).
  static void start(double tension) => _send('start', tension);

  /// The buzz as it is now: stronger and higher the tauter.
  static void tension(double tension) => _send('tension', tension);

  static void stop() => _send('stop');

  /// One knock: drawn far enough. The buzz stops with it.
  static void knock() => _send('knock');
}
