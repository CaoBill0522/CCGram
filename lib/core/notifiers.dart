import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Runs [notify] now, or right after the current frame if widgets are being built or
/// laid out: notifying listeners in the middle of a build is an error in Flutter.
void notifySafely(VoidCallback notify) {
  final binding = SchedulerBinding.instance;
  if (binding.schedulerPhase == SchedulerPhase.persistentCallbacks) {
    binding.addPostFrameCallback((_) => notify());
  } else {
    notify();
  }
}

class Pulse extends ChangeNotifier {
  bool _queued = false;

  void pulse() {
    if (_queued) return;
    _queued = true;
    notifySafely(() {
      _queued = false;
      notifyListeners();
    });
  }
}

/// One lightweight [Listenable] per key, so a widget can rebuild when *its* chat, user
/// or file changes instead of on every TDLib update.
class KeyedNotifier<K> {
  final Map<K, Pulse> _pulses = {};

  Listenable of(K key) => _pulses.putIfAbsent(key, Pulse.new);

  void notify(K key) => _pulses[key]?.pulse();
}
