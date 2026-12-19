// Mini Apps (小程序): the bots added to the attachment menu, and word that a
// Mini App's message went out (after which it closes).
import 'dart:async';

import '../td/td_json.dart';
import 'notifiers.dart';

class MiniAppStore {
  /// [attachBots] changed.
  final pulse = Pulse();

  /// TDLib's `attachmentMenuBot`s: Mini Apps the user added to the attachment menu.
  List<Json> attachBots = const [];

  final _sent = StreamController<int>.broadcast(sync: true);

  /// Launch ids of Mini Apps that sent a message on the user's behalf.
  Stream<int> get messageSent => _sent.stream;

  void handle(Json u) {
    switch (u.type) {
      case 'updateAttachmentMenuBots':
        attachBots = u.l('bots');
        pulse.pulse();
      case 'updateWebAppMessageSent':
        _sent.add(u.i('web_app_launch_id'));
    }
  }
}
