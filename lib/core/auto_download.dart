// What is downloaded without being tapped (自动下载), on mobile data and on
// Wi-Fi apart, and which of the two the phone is on now. The rest waits for a tap.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'extras.dart';

/// What one kind of network lets through.
class AutoDownloadRules {
  const AutoDownloadRules({required this.photos, required this.gifs, required this.videoMb, required this.fileMb});

  /// Photos in messages.
  final bool photos;

  /// GIFs and round video messages (up to 10 MB).
  final bool gifs;

  /// Videos up to this size, in MB; 0 for none.
  final int videoMb;

  /// Files up to this size, in MB; 0 for none.
  final int fileMb;

  static const wifiDefault = AutoDownloadRules(photos: true, gifs: true, videoMb: 0, fileMb: 0);
  static const mobileDefault = AutoDownloadRules(photos: true, gifs: true, videoMb: 0, fileMb: 0);

  AutoDownloadRules copyWith({bool? photos, bool? gifs, int? videoMb, int? fileMb}) =>
      AutoDownloadRules(photos: photos ?? this.photos, gifs: gifs ?? this.gifs, videoMb: videoMb ?? this.videoMb, fileMb: fileMb ?? this.fileMb);

  Map<String, Object> toJson() => {'photos': photos, 'gifs': gifs, 'videoMb': videoMb, 'fileMb': fileMb};

  static AutoDownloadRules fromJson(Map<String, dynamic>? j, AutoDownloadRules fallback) => j == null
      ? fallback
      : AutoDownloadRules(
          photos: j['photos'] as bool? ?? fallback.photos,
          gifs: j['gifs'] as bool? ?? fallback.gifs,
          videoMb: j['videoMb'] as int? ?? fallback.videoMb,
          fileMb: j['fileMb'] as int? ?? fallback.fileMb,
        );
}

class AutoDownload extends ChangeNotifier {
  AutoDownload._();

  static final instance = AutoDownload._();
  static const _channel = MethodChannel('ccgram/network');

  /// 'wifi', 'cellular', 'other' or 'none'. Until the phone says, Wi-Fi.
  String network = 'wifi';
  bool _started = false;

  bool get onMobile => network == 'cellular';

  /// Called with the network whenever it changes (for TDLib's statistics).
  final List<void Function(String network)> _watchers = [];

  void watch(void Function(String network) onChange) {
    _watchers.add(onChange);
    onChange(network);
  }

  Future<void> start() async {
    if (_started) return;
    _started = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _set('${call.arguments}');
    });
    try {
      _set(await _channel.invokeMethod<String>('current') ?? 'wifi');
    } on MissingPluginException {
      // Not on a phone (tests): Wi-Fi.
    }
  }

  void _set(String value) {
    if (value == network) return;
    network = value;
    for (final w in _watchers) {
      w(value);
    }
    notifyListeners();
  }

  /// Sets the network by hand, in tests.
  @visibleForTesting
  void debugSetNetwork(String value) => _set(value);

  AutoDownloadRules rulesFor({required bool mobile}) => mobile ? Extras.instance.autoDownloadMobile : Extras.instance.autoDownloadWifi;

  AutoDownloadRules get current => rulesFor(mobile: onMobile);

  void setRules({required bool mobile, required AutoDownloadRules rules}) {
    if (mobile) {
      Extras.instance.autoDownloadMobile = rules;
    } else {
      Extras.instance.autoDownloadWifi = rules;
    }
    notifyListeners();
  }

  bool get photos => current.photos;
  bool get gifs => current.gifs;
  bool video(int bytes) => current.videoMb > 0 && bytes > 0 && bytes <= current.videoMb << 20;
  bool file(int bytes) => current.fileMb > 0 && bytes > 0 && bytes <= current.fileMb << 20;
}

/// TDLib's `NetworkType` for [network].
Map<String, Object> tdNetworkType(String network) => {
  '@type': switch (network) {
    'cellular' => 'networkTypeMobile',
    'none' => 'networkTypeNone',
    'other' => 'networkTypeOther',
    _ => 'networkTypeWiFi',
  },
};
