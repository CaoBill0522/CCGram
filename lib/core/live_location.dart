// Live locations shared from this phone. While CCGram runs, each one follows the
// phone now and then until it runs out or is stopped; with CCGram closed it
// stays where it was last put.
import 'dart:async';

import '../td/td_json.dart';
import 'device_location.dart';
import 'session.dart';

class LiveLocations {
  LiveLocations._();

  static final instance = LiveLocations._();

  /// How often the location is moved.
  static const every = Duration(seconds: 30);

  final _sharing = <_Shared>[];
  Timer? _timer;
  StreamSubscription<Json>? _sends;

  /// Starts following the phone with [message] (as returned by sendMessage,
  /// under its temporary id until the server gives it one) for [period] seconds.
  void share(Session session, Json message, int period) {
    _sharing.add(
      _Shared(
        session,
        message.i('chat_id'),
        message.i('id'),
        period,
        DateTime.fromMillisecondsSinceEpoch(message.i('date') * 1000).add(Duration(seconds: period)),
      ),
    );
    // Sent: the message's id changes.
    _sends ??= session.messageUpdates.where((u) => u.type == 'updateMessageSendSucceeded').listen((u) {
      for (final s in _sharing) {
        if (s.chatId == u.o('message')?.i('chat_id') && s.messageId == u.i('old_message_id')) s.messageId = u.o('message')!.i('id');
      }
    });
    _timer ??= Timer.periodic(every, (_) => _move());
  }

  /// Whether this phone keeps the live location in [message] moving.
  bool isSharing(int chatId, int messageId) => _sharing.any((s) => s.chatId == chatId && s.messageId == messageId);

  /// Ends the live location in a message of this account's, wherever it was
  /// started.
  Future<void> stop(Session session, int chatId, int messageId) async {
    _sharing.removeWhere((s) => s.chatId == chatId && s.messageId == messageId);
    _idle();
    await session.send('editMessageLiveLocation', {'chat_id': chatId, 'message_id': messageId, 'reply_markup': null, 'location': null});
  }

  Future<void> _move() async {
    _sharing.removeWhere((s) => DateTime.now().isAfter(s.until));
    if (_idle()) return;
    final Json here;
    try {
      here = await DeviceLocation.current();
    } catch (_) {
      return;
    }
    for (final s in List.of(_sharing)) {
      s.session
          .send('editMessageLiveLocation', {
            'chat_id': s.chatId,
            'message_id': s.messageId,
            'reply_markup': null,
            'location': {'@type': 'liveLocation', 'location': here, 'live_period': s.period, 'heading': 0, 'proximity_alert_radius': 0},
          })
          // Stopped elsewhere, or deleted.
          .catchError((Object _) {
            _sharing.remove(s);
            return const <String, dynamic>{};
          });
    }
  }

  /// Stops the clock once nothing is shared. True if so.
  bool _idle() {
    if (_sharing.isNotEmpty) return false;
    _timer?.cancel();
    _timer = null;
    _sends?.cancel();
    _sends = null;
    return true;
  }
}

class _Shared {
  _Shared(this.session, this.chatId, this.messageId, this.period, this.until);

  final Session session;
  final int chatId;
  int messageId;
  final int period;
  final DateTime until;
}
