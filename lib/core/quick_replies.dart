// Quick replies (快捷回复, Telegram Business): messages saved under a short
// name, sent in a private chat by typing "/name". Greeting and away messages
// are quick replies too ("hello", "away").
import 'package:flutter/foundation.dart';

import '../td/td_client.dart';
import '../td/td_json.dart';

class QuickReplyStore extends ChangeNotifier {
  QuickReplyStore(this._client);

  final TdClient _client;

  /// The shortcuts (`quickReplyShortcut`), in the account's order.
  List<Json> get shortcuts => [for (final id in _order) ?_shortcuts[id]];
  final Map<int, Json> _shortcuts = {};
  List<int> _order = const [];

  /// The messages of each shortcut (`quickReplyMessage`), once loaded.
  final Map<int, List<Json>> messages = {};

  bool _loaded = false;

  /// Asks for the shortcuts once; they arrive as updates.
  void load() {
    if (_loaded) return;
    _loaded = true;
    _client.post('loadQuickReplyShortcuts', const {});
  }

  void loadMessages(int shortcutId) => _client.post('loadQuickReplyShortcutMessages', {'shortcut_id': shortcutId});

  Json? byName(String name) => _shortcuts.values.where((s) => s.s('name') == name).firstOrNull;

  /// Those whose name starts with [prefix].
  List<Json> matching(String prefix) => [
    for (final s in shortcuts)
      if (s.s('name').toLowerCase().startsWith(prefix.toLowerCase())) s,
  ];

  void handle(Json u) {
    switch (u.type) {
      case 'updateQuickReplyShortcut':
        final s = u.o('shortcut');
        if (s == null) return;
        _shortcuts[s.i('id')] = s;
        if (!_order.contains(s.i('id'))) _order = [..._order, s.i('id')];
      case 'updateQuickReplyShortcutDeleted':
        _shortcuts.remove(u.i('shortcut_id'));
        messages.remove(u.i('shortcut_id'));
        _order = [
          for (final id in _order)
            if (id != u.i('shortcut_id')) id,
        ];
      case 'updateQuickReplyShortcuts':
        _order = u.li('shortcut_ids');
      case 'updateQuickReplyShortcutMessages':
        messages[u.i('shortcut_id')] = u.l('messages');
      default:
        return;
    }
    notifyListeners();
  }
}
