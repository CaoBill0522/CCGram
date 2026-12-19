// Saved Messages by where they came from (收藏夹按来源分组): Telegram files
// each saved message under the chat it was forwarded from, and one's own
// notes under "My Notes".
import 'package:flutter/foundation.dart';

import '../td/td_client.dart';
import '../td/td_json.dart';

class SavedTopicStore extends ChangeNotifier {
  SavedTopicStore(this._client);

  final TdClient _client;
  final Map<int, Json> _topics = {};
  int count = 0;
  bool _loading = false;

  /// The topics (`savedMessagesTopic`), pinned first, then the latest.
  List<Json> get topics => _topics.values.toList()..sort((a, b) => b.i('order').compareTo(a.i('order')));

  Json? operator [](int id) => _topics[id];

  /// Asks for the topics; they arrive as updates.
  Future<void> load() async {
    if (_loading) return;
    _loading = true;
    try {
      await _client.send('loadSavedMessagesTopics', {'limit': 100});
    } catch (_) {
      // All loaded already: TDLib answers 404.
    } finally {
      _loading = false;
    }
  }

  void handle(Json u) {
    switch (u.type) {
      case 'updateSavedMessagesTopic':
        final t = u.o('topic');
        if (t == null) return;
        if (t.i('order') == 0) {
          _topics.remove(t.i('id'));
        } else {
          _topics[t.i('id')] = t;
        }
      case 'updateSavedMessagesTopicCount':
        count = u.i('topic_count');
      default:
        return;
    }
    notifyListeners();
  }
}

/// The id of the Saved Messages topic [message] is in, or 0.
int savedTopicIdOf(Json message) {
  final t = message.o('topic_id');
  return t?.type == 'messageTopicSavedMessages' ? t!.i('saved_messages_topic_id') : 0;
}
