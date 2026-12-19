// Topics (话题): groups split into topics, each with its own messages. The
// topics of the groups opened so far, kept up to date as messages come in and
// names, read marks and pins change.
import 'package:flutter/foundation.dart';

import '../td/td_client.dart';
import '../td/td_json.dart';
import 'notifiers.dart';

/// Which topic of a group [message] is in: its id, or 0 when it names none
/// (in a group with topics, that is the General one).
int forumTopicIdOf(Json message) {
  final t = message.o('topic_id');
  return t?.type == 'messageTopicForum' ? t!.i('forum_topic_id') : 0;
}

class ForumTopicStore {
  ForumTopicStore(this._client);

  final TdClient _client;

  /// TDLib's `forumTopic`s, by chat and then by topic id.
  final Map<int, Map<int, Json>> _topics = {};

  /// `forumTopicInfo`s of topics known only by name (from an update, or asked
  /// for one at a time), by chat and then by topic id.
  final Map<int, Map<int, Json>> _infos = {};
  final Map<int, _Paging> _paging = {};
  final Set<String> _fetching = {};
  final _pulse = KeyedNotifier<int>();

  /// Fires when [chatId]'s topics change.
  Listenable listenable(int chatId) => _pulse.of(chatId);

  /// Whether the list of [chatId]'s topics has been asked for.
  bool isLoaded(int chatId) => _paging.containsKey(chatId);

  /// Whether more of [chatId]'s topics are left to load.
  bool hasMore(int chatId) => _paging[chatId]?.more ?? true;

  /// [chatId]'s topics loaded so far, in the order to show them: pinned ones
  /// first, then the latest message's.
  List<Json> of(int chatId) => sortTopics(_topics[chatId]?.values ?? const []);

  static List<Json> sortTopics(Iterable<Json> topics) => topics.toList()..sort(_compare);

  static int _compare(Json a, Json b) {
    final pa = a.b('is_pinned'), pb = b.b('is_pinned');
    if (pa != pb) return pa ? -1 : 1;
    if (!pa) {
      final da = a.o('last_message')?.i('date') ?? a.o('info')?.i('creation_date') ?? 0;
      final db = b.o('last_message')?.i('date') ?? b.o('info')?.i('creation_date') ?? 0;
      if (da != db) return db.compareTo(da);
    }
    return _order(b).compareTo(_order(a));
  }

  static int _order(Json t) => int.tryParse('${t['order'] ?? 0}') ?? 0;

  Json? topic(int chatId, int topicId) => _topics[chatId]?[topicId];

  /// The General topic, once the list is loaded.
  Json? general(int chatId) => _topics[chatId]?.values.where((t) => t.o('info')?.b('is_general') ?? false).firstOrNull;

  /// What is known of a topic: its name, icon, whether it is closed. Unknown
  /// ones are asked for (once); listeners hear when they arrive.
  Json? info(int chatId, int topicId) {
    if (topicId == 0) return general(chatId)?.o('info');
    final known = _topics[chatId]?[topicId]?.o('info') ?? _infos[chatId]?[topicId];
    if (known == null) _fetch(chatId, topicId);
    return known;
  }

  /// The topic [message] is in, if it is known (else asked for).
  Json? infoOf(Json message) => info(message.i('chat_id'), forumTopicIdOf(message));

  /// Loads the first page of [chatId]'s topics, replacing what was there.
  Future<void> load(int chatId) async {
    final paging = _paging[chatId] = _Paging();
    await _page(chatId, paging, replace: true);
  }

  Future<void> loadMore(int chatId) async {
    final paging = _paging[chatId];
    if (paging == null) return load(chatId);
    if (!paging.more || paging.busy) return;
    await _page(chatId, paging);
  }

  Future<void> _page(int chatId, _Paging paging, {bool replace = false}) async {
    paging.busy = true;
    try {
      final r = await _client.send('getForumTopics', {
        'chat_id': chatId,
        'query': '',
        'offset_date': paging.date,
        'offset_message_id': paging.messageId,
        'offset_forum_topic_id': paging.topicId,
        'limit': 50,
      });
      final list = r.l('topics');
      final map = replace ? <int, Json>{} : (_topics[chatId] ?? <int, Json>{});
      for (final t in list) {
        map[t.o('info')!.i('forum_topic_id')] = t;
      }
      _topics[chatId] = map;
      paging
        ..date = r.i('next_offset_date')
        ..messageId = r.i('next_offset_message_id')
        ..topicId = r.i('next_offset_forum_topic_id')
        ..more = list.isNotEmpty && (r.i('next_offset_date') != 0 || r.i('next_offset_message_id') != 0 || r.i('next_offset_forum_topic_id') != 0);
    } catch (e) {
      debugPrint('getForumTopics failed: $e');
      paging.more = false;
    } finally {
      paging.busy = false;
      _pulse.notify(chatId);
    }
  }

  /// Topics of [chatId] whose name has [query] in it (asked of Telegram, not kept).
  Future<List<Json>> search(int chatId, String query) async {
    final r = await _client.send('getForumTopics', {
      'chat_id': chatId,
      'query': query,
      'offset_date': 0,
      'offset_message_id': 0,
      'offset_forum_topic_id': 0,
      'limit': 50,
    });
    return sortTopics(r.l('topics'));
  }

  /// Asks for one topic as it is now, and keeps it.
  Future<Json?> refresh(int chatId, int topicId) async {
    try {
      final t = await _client.send('getForumTopic', {'chat_id': chatId, 'forum_topic_id': topicId});
      (_topics[chatId] ??= {})[topicId] = t;
      _pulse.notify(chatId);
      return t;
    } catch (e) {
      debugPrint('getForumTopic failed: $e');
      return null;
    }
  }

  Future<void> _fetch(int chatId, int topicId) async {
    final key = '$chatId:$topicId';
    if (!_fetching.add(key)) return;
    final t = await refresh(chatId, topicId);
    // Not found: asking again would not help.
    if (t == null) (_infos[chatId] ??= {})[topicId] = {'@type': 'forumTopicInfo', 'chat_id': chatId, 'forum_topic_id': topicId, 'name': ''};
  }

  /// Changes a topic here at once, as Telegram will (its update follows).
  void patch(int chatId, int topicId, void Function(Json topic) apply) {
    final t = _topics[chatId]?[topicId];
    if (t == null) return;
    apply(t);
    _pulse.notify(chatId);
  }

  /// Drops a deleted topic.
  void remove(int chatId, int topicId) {
    if (_topics[chatId]?.remove(topicId) != null) _pulse.notify(chatId);
  }

  void handle(Json u) {
    switch (u.type) {
      case 'updateForumTopicInfo':
        final info = u.o('info')!;
        final chatId = info.i('chat_id'), id = info.i('forum_topic_id');
        final t = _topics[chatId]?[id];
        if (t != null) {
          t['info'] = info;
        } else {
          (_infos[chatId] ??= {})[id] = info;
          // A new topic in a list on screen: the whole of it.
          if (isLoaded(chatId)) refresh(chatId, id);
        }
        _pulse.notify(chatId);
      case 'updateForumTopic':
        final chatId = u.i('chat_id'), id = u.i('forum_topic_id');
        final t = _topics[chatId]?[id];
        if (t == null) return;
        final readBefore = t.i('last_read_inbox_message_id');
        for (final k in const [
          'is_pinned',
          'last_read_inbox_message_id',
          'last_read_outbox_message_id',
          'unread_mention_count',
          'unread_reaction_count',
          'unread_poll_vote_count',
          'notification_settings',
          'draft_message',
        ]) {
          if (u.containsKey(k)) t[k] = u[k];
        }
        // The update has no count of unread messages: read up to here, it is asked for.
        if (u.i('last_read_inbox_message_id') != readBefore) {
          final last = t.o('last_message')?.i('id') ?? 0;
          if (u.i('last_read_inbox_message_id') >= last) {
            t['unread_count'] = 0;
          } else {
            refresh(chatId, id);
          }
        }
        _pulse.notify(chatId);
      case 'updateNewMessage':
        final m = u.o('message')!;
        if (m.o('scheduling_state') != null) return;
        final t = _topicOf(m);
        if (t == null) return;
        if ((t.o('last_message')?.i('id') ?? 0) < m.i('id')) t['last_message'] = m;
        if (!m.b('is_outgoing') && m.i('id') > t.i('last_read_inbox_message_id')) t['unread_count'] = t.i('unread_count') + 1;
        _pulse.notify(m.i('chat_id'));
      case 'updateMessageSendSucceeded':
        final m = u.o('message')!;
        final t = _topicOf(m);
        if (t != null && t.o('last_message')?.i('id') == u.i('old_message_id')) {
          t['last_message'] = m;
          _pulse.notify(m.i('chat_id'));
        }
      case 'updateMessageContent':
        final chatId = u.i('chat_id');
        for (final t in _topics[chatId]?.values ?? const <Json>[]) {
          final last = t.o('last_message');
          if (last?.i('id') != u.i('message_id')) continue;
          last!['content'] = u['new_content'];
          _pulse.notify(chatId);
        }
      case 'updateDeleteMessages':
        if (!u.b('is_permanent') || u.b('from_cache')) return;
        final chatId = u.i('chat_id');
        final ids = u.li('message_ids').toSet();
        for (final t in [...?_topics[chatId]?.values]) {
          if (ids.contains(t.o('last_message')?.i('id'))) refresh(chatId, t.o('info')!.i('forum_topic_id'));
        }
    }
  }

  /// The loaded topic [message] goes in; null if the chat's topics are not loaded.
  Json? _topicOf(Json message) {
    final chatId = message.i('chat_id');
    final topics = _topics[chatId];
    if (topics == null) return null;
    final id = forumTopicIdOf(message);
    if (id == 0) return general(chatId);
    final t = topics[id];
    if (t == null) refresh(chatId, id);
    return t;
  }
}

class _Paging {
  int date = 0, messageId = 0, topicId = 0;
  bool more = true;
  bool busy = false;
}
