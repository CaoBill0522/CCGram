// Where the phone is, for sending a location (AppLocation in AppDelegate.swift).
import 'package:flutter/services.dart';

import '../td/td_json.dart';

/// Why the location could not be had.
enum LocationProblem { denied, failed }

class LocationUnavailable implements Exception {
  const LocationUnavailable(this.problem);

  final LocationProblem problem;
}

abstract final class DeviceLocation {
  static const _channel = MethodChannel('ccgram/location');

  /// Stands in for the phone in tests and the demo.
  static Future<Json> Function()? override;

  /// The phone's location as TDLib's `location`, asking for permission the
  /// first time. Throws [LocationUnavailable].
  static Future<Json> current() async {
    final o = override;
    if (o != null) return o();
    try {
      final r = await _channel.invokeMapMethod<String, Object?>('current');
      return {
        '@type': 'location',
        'latitude': (r?['latitude'] as num?)?.toDouble() ?? 0,
        'longitude': (r?['longitude'] as num?)?.toDouble() ?? 0,
        // TDLib takes 0-1500 metres.
        'horizontal_accuracy': ((r?['accuracy'] as num?)?.toDouble() ?? 0).clamp(0, 1500),
      };
    } on PlatformException catch (e) {
      throw LocationUnavailable(e.code == 'denied' ? LocationProblem.denied : LocationProblem.failed);
    } on MissingPluginException {
      throw const LocationUnavailable(LocationProblem.failed);
    }
  }
}
