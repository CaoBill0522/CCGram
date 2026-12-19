import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../addons.dart';
import '../../core/format.dart';
import '../../core/live_location.dart';
import '../../core/video_note_camera.dart';
import '../../core/media_probe.dart';
import '../../core/notifiers.dart';
import '../../core/protected_content.dart';
import '../../core/session.dart';
import '../../core/voice_files.dart';
import '../../td/td_json.dart';
import '../../l10n/l10n.dart';
import 'gif_panel.dart';

/// Part of a chat shown on its own: the comments under a channel post (a
/// thread in the channel's discussion group, which starts from the post's copy
/// there), or one topic of a group split into topics (话题).
class MessageThread {
  MessageThread.fromInfo(Json info, {required this.channelId})
    : id = info.i('message_thread_id'),
      topicInfo = null,
      starters = info.l('messages'),
      replyCount = info.o('reply_info')?.i('reply_count') ?? 0,
      lastMessageId = info.o('reply_info')?.i('last_message_id') ?? 0,
      lastReadInbox = info.o('reply_info')?.i('last_read_inbox_message_id') ?? 0,
      unread = info.i('unread_message_count'),
      draft = info.o('draft_message');

  /// A topic, from TDLib's `forumTopic`.
  MessageThread.forumTopic(Json topic)
    : id = topic.o('info')!.i('forum_topic_id'),
      topicInfo = topic.o('info'),
      channelId = 0,
      starters = const [],
      replyCount = 0,
      lastMessageId = topic.o('last_message')?.i('id') ?? 0,
      lastReadInbox = topic.i('last_read_inbox_message_id'),
      unread = topic.i('unread_count'),
      draft = topic.o('draft_message');

  /// A part of Saved Messages, from TDLib's `savedMessagesTopic`: the messages
  /// saved from one chat, or one's own notes.
  MessageThread.savedTopic(Json topic)
    : id = topic.i('id'),
      topicInfo = null,
      savedTopic = topic,
      channelId = 0,
      starters = const [],
      replyCount = 0,
      lastMessageId = topic.o('last_message')?.i('id') ?? 0,
      lastReadInbox = 0,
      unread = 0,
      draft = topic.o('draft_message');

  /// The thread's id in the discussion group (the id of the post's copy), or
  /// the topic's id.
  final int id;

  /// A Saved Messages topic as it was when opened.
  Json? savedTopic;

  bool get isSaved => savedTopic != null;

  /// Saved Messages' "My Notes", where what one sends there goes.
  bool get isMyNotes => savedTopic?.o('type')?.type == 'savedMessagesTopicTypeMyNotes';

  /// A topic's `forumTopicInfo` as it was when opened; null for comments.
  final Json? topicInfo;

  bool get isTopic => topicInfo != null;

  /// The General topic, where messages that name no topic go.
  bool get isGeneral => topicInfo?.b('is_general') ?? false;

  /// The post as it is in the discussion group, newest first (several for an album).
  final List<Json> starters;

  /// The channel the post is in.
  final int channelId;
  int replyCount;
  int lastMessageId;
  final int lastReadInbox;
  final int unread;
  final Json? draft;

  bool isStarter(int messageId) => starters.any((m) => m.i('id') == messageId);

  /// Whether [message] is a comment in this thread, or in this topic.
  bool holds(Json message) {
    final topic = message.o('topic_id');
    if (isSaved) return topic?.type == 'messageTopicSavedMessages' && topic!.i('saved_messages_topic_id') == id;
    if (isTopic) {
      if (topic?.type == 'messageTopicForum') return topic!.i('forum_topic_id') == id;
      return isGeneral && topic == null;
    }
    return topic?.type == 'messageTopicThread' && topic!.i('message_thread_id') == id;
  }

  /// What a message sent into the thread or topic carries. One sent to no
  /// topic goes to General.
  Json get topic => isSaved
      ? const {}
      : isTopic
      ? (isGeneral
            ? const {}
            : {
                'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': id},
              })
      : {
          'topic_id': {'@type': 'messageTopicThread', 'message_thread_id': id},
        };
}

/// Holds the loaded window of one chat's history and keeps it in sync with TDLib updates.
///
/// [messages] is newest-first, which matches a reversed list view.
class ChatController extends ChangeNotifier {
  ChatController(this.session, this.chatId, {this.thread});

  final Session session;
  final int chatId;

  /// When showing a channel post's comments: their thread, in [chatId] (the
  /// discussion group); or one topic of [chatId]. History, updates, sending
  /// and reading keep to it.
  final MessageThread? thread;

  /// What every message sent from here carries: the thread, if any.
  Json get _topic => thread?.topic ?? const {};

  final List<Json> messages = [];
  bool loadingOlder = false;
  bool reachedTop = false;
  bool initialLoaded = false;

  /// True when the loaded window stops short of the chat's latest message (the chat was
  /// opened at the first unread message, or jumped to an old one).
  bool hasNewer = false;
  bool loadingNewer = false;

  /// The chat's newest pinned message, shown in the bar under the title.
  Json? pinned;

  /// Message the list should show first when it is built (first unread / jump target).
  int initialTargetId = 0;
  bool _disposed = false;

  /// `last_read_inbox_message_id` when the chat was opened; marks where "unread" starts.
  int unreadAnchorId = 0;
  int unreadCountAtOpen = 0;

  /// Translations produced by the AI, keyed by message id.
  final Map<int, String> translations = {};
  final Set<int> translating = {};

  /// Voice notes turned into text on this device, keyed by message id.
  final Map<int, String> transcripts = {};
  final Set<int> transcribing = {};

  /// Messages hidden by a block keyword that the user chose to show anyway.
  final Set<int> revealedBlocked = {};

  /// Message to tint briefly after jumping to it.
  int flashId = 0;

  /// When messages came in while the chat was open, so they can rise into view.
  final Map<int, DateTime> _arrivals = {};

  /// When [messageId] came in, if that was a moment ago.
  DateTime? arrivedAt(int messageId) {
    final at = _arrivals[messageId];
    if (at == null) return null;
    if (DateTime.now().difference(at) < const Duration(seconds: 1)) return at;
    _arrivals.remove(messageId);
    return null;
  }

  final Map<int, Future<Json?>> _replied = {};

  StreamSubscription<Json>? _sub;
  final Set<int> _pendingViews = {};

  /// Read messages already reported for their unread mention.
  final Set<int> _mentionsReported = {};
  Timer? _viewTimer;

  Json? get chat => session.chats[chatId];

  /// What this build adds to the chat, if anything (see addons.dart).
  late final ChatAddon? addon = Addons.instance.forChat(this);

  /// How many of the others in this group have read each sent message, as
  /// Telegram says (-1: it would not say), and in which round of reading it was
  /// asked. Each time someone reads further a new round starts: the ones not read
  /// by everyone keep showing their count until asked again, one ask at a time.
  final Map<int, int> _readers = {};
  final Map<int, int> _readersRound = {};
  final Set<int> _askingReaders = {};
  int _readRound = 0;

  /// The answers that came in shown together, not a rebuild for each.
  Timer? _readersShown;

  /// The members of this group other than me, when Telegram tells who read a
  /// message here: a group, not a channel, of at most 100. 0 otherwise.
  int get readersPossible {
    final type = chat?.o('type');
    final int count;
    switch (type?.type) {
      case 'chatTypeBasicGroup':
        count = session.users.basicGroups[type!.i('basic_group_id')]?.i('member_count') ?? 0;
      case 'chatTypeSupergroup' when !type!.b('is_channel'):
        final id = type.i('supergroup_id');
        final known = session.users.supergroups[id]?.i('member_count') ?? 0;
        count = known != 0 ? known : session.users.supergroupFull[id]?.i('member_count') ?? 0;
      default:
        return 0;
    }
    return count > 1 && count <= 100 ? count - 1 : 0;
  }

  /// How many of the others have read the sent message [m], once known; asks
  /// when it is not. Null outside small groups and for messages over a week
  /// old, which Telegram keeps no readers for.
  int? readersOf(Json m) {
    if (readersPossible == 0) return null;
    final age = DateTime.now().millisecondsSinceEpoch ~/ 1000 - m.i('date');
    if (age > 7 * 86400) return null;
    final id = m.i('id');
    final known = _readers[id];
    final stale = known != null && known >= 0 && known < readersPossible && _readersRound[id] != _readRound;
    if ((known == null || stale) && _askingReaders.add(id)) {
      // An answer to an ask from before someone read further is kept but counts
      // as old, so it is asked again rather than shown as the last word.
      final round = _readRound;
      session
          .send('getMessageViewers', {'chat_id': chatId, 'message_id': id})
          .then((r) => _readers[id] = r.l('viewers').length, onError: (_) => _readers[id] = -1)
          .whenComplete(() {
            _readersRound[id] = round;
            _askingReaders.remove(id);
            _readersShown ??= Timer(const Duration(milliseconds: 150), () {
              _readersShown = null;
              _notify();
            });
          });
    }
    return known == null || known < 0 ? null : known;
  }

  /// The reactions on each message as it was last drawn, to tell one just added.
  final Map<int, Set<String>> _reactionsSeen = {};

  /// Which of [keys] (the reactions now on [m]) were not there when it was last
  /// drawn: none the first time it is drawn.
  Set<String> freshReactions(Json m, List<String> keys) {
    final now = keys.toSet();
    final before = _reactionsSeen[m.i('id')];
    _reactionsSeen[m.i('id')] = now;
    return before == null ? const {} : now.difference(before);
  }

  /// How long a deleted message takes to break up into dust and fold away.
  static const leaveTime = Duration(milliseconds: 1000);

  /// Deleted messages still shown for a moment while they break up into dust.
  final Set<int> _leaving = {};
  bool isLeaving(int id) => _leaving.contains(id);

  /// Takes the messages [ids] out of the chat: those shown break up into dust
  /// first (as in Telegram), then all of them go.
  /// Takes [ids] off the screen, the way a deleted message goes.
  void leave(Set<int> ids) => _leave(ids);

  /// Redraws whatever shows this chat, after [messages] was changed from outside.
  void refresh() => _notify();

  void _leave(Set<int> ids) {
    final here = {
      for (final m in messages)
        if (ids.contains(m.i('id'))) m.i('id'),
    };
    if (here.isEmpty) return;
    _leaving.addAll(here);
    _notify();
    Timer(leaveTime, () {
      if (_disposed) return;
      messages.removeWhere((m) => here.contains(m.i('id')));
      _leaving.removeAll(here);
      _notify();
    });
  }

  /// Opens the chat at [focusMessageId] if given, else at the first unread message,
  /// else at the latest message.
  Future<void> open({int? focusMessageId}) async {
    final c = await session.chats.ensure(chatId);
    final t = thread;
    unreadAnchorId = t?.lastReadInbox ?? c?.i('last_read_inbox_message_id') ?? 0;
    unreadCountAtOpen = t?.unread ?? c?.i('unread_count') ?? 0;
    _sub = session.messageUpdates.listen(_onUpdate);
    session.post('openChat', {'chat_id': chatId});
    final lastId = t?.lastMessageId ?? c?.o('last_message')?.i('id') ?? 0;
    if (focusMessageId != null) {
      await _loadAround(focusMessageId);
      initialTargetId = focusMessageId;
    } else if (unreadCountAtOpen > 0 && unreadAnchorId != 0 && lastId > unreadAnchorId) {
      await _loadAround(unreadAnchorId);
      // The oldest loaded message that is still unread.
      for (final m in messages.reversed) {
        if (m.i('id') > unreadAnchorId) {
          initialTargetId = m.i('id');
          break;
        }
      }
    } else {
      await loadOlder();
    }
    initialLoaded = true;
    // A discussion group's pinned message is not the comments'.
    if (thread == null || thread!.isTopic) loadPinned();
    _notify();
  }

  /// A page of history: of the chat, the thread or the topic.
  Future<Json> _history(int from, int offset, int limit) => switch (thread) {
    null => session.send('getChatHistory', {'chat_id': chatId, 'from_message_id': from, 'offset': offset, 'limit': limit, 'only_local': false}),
    final t when t.isSaved => session.send('getSavedMessagesTopicHistory', {
      'saved_messages_topic_id': t.id,
      'from_message_id': from,
      'offset': offset,
      'limit': limit,
    }),
    final t when t.isTopic => session.send('getForumTopicHistory', {
      'chat_id': chatId,
      'forum_topic_id': t.id,
      'from_message_id': from,
      'offset': offset,
      'limit': limit,
    }),
    final t => session.send('getMessageThreadHistory', {'chat_id': chatId, 'message_id': t.id, 'from_message_id': from, 'offset': offset, 'limit': limit}),
  };

  /// Replaces the window with the messages around [messageId].
  Future<void> _loadAround(int messageId) async {
    messages.clear();
    reachedTop = false;
    hasNewer = false;
    try {
      final r = await _history(messageId, -30, 60);
      messages.addAll(r.l('messages'));
      messages.sort((a, b) => b.i('id').compareTo(a.i('id')));
    } catch (e) {
      debugPrint('loadAround failed: $e');
    }
    _updateHasNewer();
    addon?.afterLoad();
    // TDLib may return a short page; make sure there is context above the target.
    final older = messages.where((m) => m.i('id') <= messageId).length;
    if (older < 15) await loadOlder(minimum: 20);
  }

  /// The beginning is loaded. A thread's history leaves out the post it starts
  /// from: that goes at the top.
  void _reachTop() {
    reachedTop = true;
    final t = thread;
    if (t == null) return;
    final known = {for (final m in messages) m.i('id')};
    for (final m in t.starters) {
      if (known.add(m.i('id'))) messages.add(m);
    }
  }

  void _updateHasNewer() {
    final lastId = thread?.lastMessageId ?? chat?.o('last_message')?.i('id') ?? 0;
    hasNewer = messages.isNotEmpty && lastId != 0 && messages.first.i('id') < lastId;
  }

  /// Loads the next page of newer messages and returns how many were put in front.
  /// The caller must shift its scroll position by that many items.
  Future<int> loadNewer() async {
    if (loadingNewer || !hasNewer || messages.isEmpty) return 0;
    loadingNewer = true;
    var added = 0;
    try {
      final r = await _history(messages.first.i('id'), -49, 50);
      final known = {for (final m in messages) m.i('id')};
      final fresh = [
        for (final m in r.l('messages'))
          if (m.i('id') > messages.first.i('id') && known.add(m.i('id'))) m,
      ]..sort((a, b) => b.i('id').compareTo(a.i('id')));
      final previousFirst = messages.first.i('id');
      messages.insertAll(0, fresh);
      if (fresh.isEmpty) {
        hasNewer = false;
      } else {
        _updateHasNewer();
      }
      addon?.afterLoad();
      // Everything now in front of what used to be the first message.
      added = indexOf(previousFirst);
      if (added < 0) added = fresh.length;
    } catch (e) {
      debugPrint('loadNewer failed: $e');
    } finally {
      loadingNewer = false;
      _notify();
    }
    return added;
  }

  /// Drops the window and reloads from the chat's latest message.
  Future<void> jumpToLatest() async {
    if (!hasNewer) return;
    messages.clear();
    reachedTop = false;
    hasNewer = false;
    _notify();
    await loadOlder();
  }

  @override
  void dispose() {
    _disposed = true;
    _readersShown?.cancel();
    _sub?.cancel();
    _viewTimer?.cancel();
    _flushViews();
    addon?.dispose();
    session.post('closeChat', {'chat_id': chatId});
    super.dispose();
  }

  void _notify() {
    notifySafely(() {
      if (!_disposed) notifyListeners();
    });
  }

  /// Loads older history. TDLib may return fewer messages than asked (even one), so
  /// keep asking until [minimum] new messages arrived or the beginning is reached.
  Future<void> loadOlder({int minimum = 30}) async {
    if (loadingOlder || reachedTop) return;
    loadingOlder = true;
    _notify();
    var got = 0;
    try {
      while (got < minimum && !_disposed) {
        final from = messages.isEmpty ? 0 : messages.last.i('id');
        final r = await _history(from, 0, 50);
        final batch = r.l('messages');
        if (batch.isEmpty) {
          _reachTop();
          break;
        }
        final known = {for (final m in messages) m.i('id')};
        var fresh = 0;
        for (final m in batch) {
          if (known.add(m.i('id'))) {
            messages.add(m);
            fresh++;
          }
        }
        if (fresh == 0) {
          _reachTop();
          break;
        }
        got += fresh;
        _notify();
      }
    } catch (e) {
      debugPrint('loadOlder failed: $e');
    } finally {
      loadingOlder = false;
      addon?.afterLoad();
      _notify();
    }
  }

  /// Makes sure [messageId] is in the loaded window, reloading around it if needed.
  /// Returns false if the message cannot be found.
  Future<bool> showMessage(int messageId) async {
    if (indexOf(messageId) >= 0) return true;
    await _loadAround(messageId);
    _notify();
    return indexOf(messageId) >= 0;
  }

  Future<void> loadPinned() async {
    Json? found;
    try {
      final t = thread;
      if (t != null && t.isTopic) {
        // The topic's own newest pinned message.
        final r = await session.send('searchChatMessages', {
          'chat_id': chatId,
          if (!t.isGeneral) 'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': t.id},
          'query': '',
          'from_message_id': 0,
          'offset': 0,
          'limit': 1,
          'filter': {'@type': 'searchMessagesFilterPinned'},
        });
        found = r.l('messages').where(t.holds).firstOrNull;
      } else {
        found = await session.send('getChatPinnedMessage', {'chat_id': chatId});
      }
    } catch (_) {
      // 404: nothing is pinned.
    }
    if (found?.i('id') != pinned?.i('id')) {
      pinned = found;
      _notify();
    }
  }

  void reveal(int messageId) {
    revealedBlocked.add(messageId);
    _notify();
  }

  void flash(int messageId) {
    flashId = messageId;
    _notify();
    Timer(const Duration(milliseconds: 1400), () {
      if (flashId == messageId) {
        flashId = 0;
        _notify();
      }
    });
  }

  /// A replied-to message that is outside the loaded window.
  Future<Json?> fetchReplied(int messageId) => _replied.putIfAbsent(messageId, () async {
    try {
      return await session.send('getMessage', {'chat_id': chatId, 'message_id': messageId});
    } catch (_) {
      return null;
    }
  });

  Future<void> translate(Json message, Future<String> Function(String text) run) async {
    final id = message.i('id');
    if (translating.contains(id)) return;
    if (translations.remove(id) != null) {
      _notify();
      return;
    }
    translating.add(id);
    _notify();
    try {
      translations[id] = await run(_textOf(message));
    } finally {
      translating.remove(id);
      _notify();
    }
  }

  String _textOf(Json message) {
    final c = message.o('content');
    if (c == null) return '';
    if (c.type == 'messageText') return c.o('text')?.s('text') ?? '';
    if (c.type == 'messagePoll') return c.o('poll')?.o('question')?.s('text') ?? '';
    return c.o('caption')?.s('text') ?? '';
  }

  int indexOf(int messageId) => messages.indexWhere((m) => m.i('id') == messageId);

  Json? byId(int messageId) {
    final i = indexOf(messageId);
    return i < 0 ? null : messages[i];
  }

  void _onUpdate(Json u) {
    if (u.type == 'updateNewMessage') {
      final m = u.o('message')!;
      if (m.i('chat_id') != chatId) return;
      if (indexOf(m.i('id')) >= 0) return;
      // Scheduled messages live in a separate list.
      if (m.o('scheduling_state') != null) return;
      final t = thread;
      if (t != null) {
        // Of the discussion group, only this thread's comments.
        if (!t.holds(m)) return;
        if (m.i('id') > t.lastMessageId) t.lastMessageId = m.i('id');
      }
      // While the window is behind the latest message the new one is not adjacent to
      // it; it gets loaded when the user scrolls down.
      if (!hasNewer) {
        messages.insert(0, m);
        _arrivals[m.i('id')] = DateTime.now();
      }
      _notify();
      return;
    }
    if (u.type == 'updateMessageSendSucceeded' || u.type == 'updateMessageSendFailed') {
      final m = u.o('message')!;
      if (m.i('chat_id') != chatId) return;
      if (m.o('scheduling_state') != null) return;
      if (thread != null && indexOf(u.i('old_message_id')) < 0 && !thread!.holds(m)) return;
      // Its id changes once sent; an entrance under way carries on under the new one.
      final arrived = _arrivals.remove(u.i('old_message_id'));
      if (arrived != null) _arrivals[m.i('id')] = arrived;
      final i = indexOf(u.i('old_message_id'));
      if (i >= 0) {
        messages[i] = m;
      } else if (indexOf(m.i('id')) < 0 && !hasNewer) {
        messages.insert(0, m);
      }
      // Server ids can reorder messages sent in quick succession.
      messages.sort((a, b) => b.i('id').compareTo(a.i('id')));
      _notify();
      return;
    }
    if (u.i('chat_id') != chatId) return;
    switch (u.type) {
      case 'updateMessageContent':
        if (addon?.onContent(u) ?? false) {
          _notify();
          return;
        }
        _patch(u.i('message_id'), (m) => m['content'] = u['new_content']);
        translations.remove(u.i('message_id'));
      case 'updateMessageEdited':
        _patch(u.i('message_id'), (m) {
          m['edit_date'] = u['edit_date'];
          m['reply_markup'] = u['reply_markup'];
        });
      case 'updateMessageInteractionInfo':
        // The post's copy counts the comments.
        final t = thread;
        if (t != null && t.isStarter(u.i('message_id'))) {
          t.replyCount = u.o('interaction_info')?.o('reply_info')?.i('reply_count') ?? t.replyCount;
          _notify();
        }
        _patch(u.i('message_id'), (m) => m['interaction_info'] = u['interaction_info']);
      case 'updateMessageIsPinned':
        _patch(u.i('message_id'), (m) => m['is_pinned'] = u['is_pinned']);
        loadPinned();
      case 'updateMessageUnreadReactions':
        _patch(u.i('message_id'), (m) => m['unread_reactions'] = u['unread_reactions']);
      case 'updateMessageMentionRead':
        // Without this the copy keeps its unread mention and is reported again on every build.
        _patch(u.i('message_id'), (m) => m['contains_unread_mention'] = false);
      case 'updateDeleteMessages':
        if (!u.b('is_permanent') || u.b('from_cache')) return;
        final ids = u.li('message_ids').toSet();
        addon?.onDeleted(ids);
        _leave(ids);
        if (pinned != null && ids.contains(pinned!.i('id'))) loadPinned();
      case 'updateChatReadOutbox':
        // Someone read further: those not read by everyone may be now.
        _readRound++;
        _notify();
      case 'updateChatReadInbox':
        _notify();
    }
  }

  void _patch(int messageId, void Function(Json m) apply) {
    final m = byId(messageId);
    if (m == null) return;
    apply(m);
    _notify();
  }

  /// Reports messages that scrolled into view so TDLib marks them read. Batched.
  void markViewed(Json message) {
    if (addon?.onViewed(message) ?? false) return;
    final t = thread;
    if (t != null) {
      // Comments and topics: read as they come into view.
      if (message.b('is_outgoing') || message.i('id') <= t.lastReadInbox || t.isStarter(message.i('id'))) return;
      if (!_pendingViews.add(message.i('id'))) return;
      _viewTimer ??= Timer(const Duration(milliseconds: 350), _flushViews);
      return;
    }
    final mention = message.b('contains_unread_mention');
    if (message.b('is_outgoing') && !mention) return;
    final id = message.i('id');
    final chatNow = chat;
    final read = message.b('is_outgoing') || (chatNow != null && id <= chatNow.i('last_read_inbox_message_id'));
    if (read && !mention) return;
    // An already-read message is reported for its mention once, not on every rebuild
    // while TDLib's updateMessageMentionRead is on its way.
    if (read && !_mentionsReported.add(id)) return;
    if (!_pendingViews.add(id)) return;
    _viewTimer ??= Timer(const Duration(milliseconds: 350), _flushViews);
  }

  /// Reports at once what [markViewed] was holding to send together.
  void flushViews() {
    _viewTimer?.cancel();
    _flushViews();
  }

  void _flushViews() {
    _viewTimer = null;
    if (_pendingViews.isEmpty) return;
    session.post('viewMessages', {
      'chat_id': chatId,
      'message_ids': _pendingViews.toList(),
      'source': {
        '@type': switch (thread) {
          null => 'messageSourceChatHistory',
          final t when t.isSaved => 'messageSourceChatHistory',
          final t when t.isTopic => 'messageSourceForumTopicHistory',
          _ => 'messageSourceMessageThreadHistory',
        },
      },
      'force_read': false,
    });
    _pendingViews.clear();
  }

  // ---------- Sending ----------

  /// The part of a message picked to reply to (引用回复): which message, the
  /// words, and where in its text they start. Goes with the next reply to it.
  ({int messageId, String text, int position})? quote;

  Json _replyTo(int? replyToId) => replyToId == null
      ? const {}
      : {
          'reply_to': {
            '@type': 'inputMessageReplyToMessage',
            'message_id': replyToId,
            if (quote case final q? when q.messageId == replyToId)
              'quote': {
                '@type': 'inputTextQuote',
                'text': {'@type': 'formattedText', 'text': q.text, 'entities': const <Json>[]},
                'position': q.position,
              },
          },
        };

  /// Sends a message into this chat.
  Future<void> _send(String type, Json params) async {
    await session.send(type, params);
    // The quote went with this reply.
    if (params.o('reply_to')?['quote'] != null) quote = null;
    addon?.afterSend();
  }

  /// [mentions] maps a piece of text (e.g. `@小王`) to the user it refers to, for
  /// people without a username. [silent] delivers without a notification sound.
  Future<void> sendText(
    String text, {
    int? replyToId,
    Map<String, int> mentions = const {},
    List<(String, int)> customEmoji = const [],
    SendWhen when = SendWhen.now,
  }) async {
    await _send('sendMessage', {
      'chat_id': chatId,
      ..._topic,
      ..._replyTo(replyToId),
      ...when.params,
      'input_message_content': {'@type': 'inputMessageText', 'text': await formatText(text, mentions: mentions, customEmoji: customEmoji), 'clear_draft': true},
    });
  }

  /// Sends a message of [content] (TDLib's `InputMessageContent`) as it is.
  Future<void> sendContent(Json content, {int? replyToId, SendWhen when = SendWhen.now}) =>
      _send('sendMessage', {'chat_id': chatId, ..._topic, ..._replyTo(replyToId), ...when.params, 'input_message_content': content});

  /// Where the phone is; for [livePeriod] seconds after it is sent, kept moving
  /// with the phone (while CCGram runs) unless 0.
  Future<void> sendLocation(Json location, {int livePeriod = 0, int? replyToId}) async {
    if (livePeriod == 0) return sendContent({'@type': 'inputMessageLocation', 'location': location}, replyToId: replyToId);
    final sent = await session.send('sendMessage', {
      'chat_id': chatId,
      ..._topic,
      ..._replyTo(replyToId),
      'input_message_content': {
        '@type': 'inputMessageLiveLocation',
        'location': {'@type': 'liveLocation', 'location': location, 'live_period': livePeriod, 'heading': 0, 'proximity_alert_radius': 0},
      },
    });
    addon?.afterSend();
    LiveLocations.instance.share(session, sent, livePeriod);
  }

  /// [user]'s card, as Telegram shows a contact.
  Future<void> sendContact(Json user, {int? replyToId}) => sendContent({
    '@type': 'inputMessageContact',
    'contact': {
      '@type': 'contact',
      'phone_number': user.s('phone_number'),
      'first_name': user.s('first_name'),
      'last_name': user.s('last_name'),
      'vcard': '',
      'user_id': user.i('id'),
    },
  }, replyToId: replyToId);

  /// What an inline bot answered, sent through it ("via @bot").
  Future<void> sendInlineResult(String queryId, String resultId, {int? replyToId}) => _send('sendInlineQueryResultMessage', {
    'chat_id': chatId,
    ..._topic,
    ..._replyTo(replyToId),
    'query_id': queryId,
    'result_id': resultId,
    'hide_via_bot': false,
  });

  /// A round video message recorded with the camera.
  Future<void> sendVideoNote(RecordedNote note, {int? replyToId}) => sendContent({
    '@type': 'inputMessageVideoNote',
    'video_note': {
      '@type': 'inputVideoNote',
      'video_note': {'@type': 'inputFileLocal', 'path': note.path},
      'thumbnail': note.thumbnail == null
          ? null
          : {
              '@type': 'inputThumbnail',
              'thumbnail': {'@type': 'inputFileLocal', 'path': note.thumbnail},
              'width': 240,
              'height': 240,
            },
      'duration': note.duration.round().clamp(1, VideoNoteCamera.maxSeconds),
      'length': note.length,
    },
    'self_destruct_type': null,
  }, replyToId: replyToId);

  /// A die (or dart, ball, slot machine…) that Telegram rolls.
  Future<void> sendDice(String emoji, {int? replyToId}) =>
      sendContent({'@type': 'inputMessageDice', 'emoji': emoji, 'clear_draft': false}, replyToId: replyToId);

  /// [text] as a `formattedText`: Markdown turned into formatting, each piece
  /// of [mentions] linked to its user, and the emoji picked as [customEmoji]
  /// (plain emoji and the custom one each stands for, in the order picked)
  /// made custom, each where it first still stands as plain.
  Future<Json> formatText(String text, {Map<String, int> mentions = const {}, List<(String, int)> customEmoji = const []}) async {
    final formatted = await _parseMarkdown(text);
    if (customEmoji.isNotEmpty) {
      final body = formatted.s('text');
      final entities = [...formatted.l('entities')];
      final taken = <int>{};
      for (final (emoji, id) in customEmoji) {
        var i = body.indexOf(emoji);
        while (i >= 0 && taken.contains(i)) {
          i = body.indexOf(emoji, i + emoji.length);
        }
        if (i < 0) continue;
        taken.add(i);
        entities.add({
          '@type': 'textEntity',
          'offset': i,
          'length': emoji.length,
          'type': {'@type': 'textEntityTypeCustomEmoji', 'custom_emoji_id': '$id'},
        });
      }
      formatted['entities'] = entities;
    }
    if (mentions.isNotEmpty) {
      final body = formatted.s('text');
      final entities = [...formatted.l('entities')];
      for (final e in mentions.entries) {
        // Offsets are UTF-16 code units, which is what Dart string indices are.
        var from = 0;
        while (true) {
          final i = body.indexOf(e.key, from);
          if (i < 0) break;
          entities.add({
            '@type': 'textEntity',
            'offset': i,
            'length': e.key.length,
            'type': {'@type': 'textEntityTypeMentionName', 'user_id': e.value},
          });
          from = i + e.key.length;
        }
      }
      formatted['entities'] = entities;
    }
    return formatted;
  }

  /// Lets users write `**bold**`, `__italic__`, `` `code` `` etc. Falls back to plain text.
  Future<Json> _parseMarkdown(String text) async {
    final plain = {'@type': 'formattedText', 'text': text, 'entities': <dynamic>[]};
    try {
      return await session.send('parseMarkdown', {'text': plain});
    } catch (_) {
      return plain;
    }
  }

  Future<void> editText(int messageId, String text) async {
    final formatted = await _parseMarkdown(text);
    final m = byId(messageId);
    if (m?.o('content')?.type == 'messageText') {
      await session.send('editMessageText', {
        'chat_id': chatId,
        'message_id': messageId,
        'input_message_content': {'@type': 'inputMessageText', 'text': formatted},
      });
    } else {
      await session.send('editMessageCaption', {'chat_id': chatId, 'message_id': messageId, 'caption': formatted});
    }
  }

  /// The `InputMessageContent` for a local photo, video or file, with [caption]
  /// (a `formattedText`, see [formatText]) under it.
  Json mediaContent(String path, {required String kind, Json? caption, MediaInfo info = const MediaInfo()}) {
    final file = {'@type': 'inputFileLocal', 'path': path};
    final cap = caption ?? {'@type': 'formattedText', 'text': '', 'entities': <dynamic>[]};
    return switch (kind) {
      'photo' => {
        '@type': 'inputMessagePhoto',
        'photo': {'@type': 'inputPhoto', 'photo': file, 'width': info.width, 'height': info.height},
        'caption': cap,
      },
      'video' => {
        '@type': 'inputMessageVideo',
        'video': {
          '@type': 'inputVideo',
          'video': file,
          if (info.thumbnail != null)
            'thumbnail': {
              '@type': 'inputThumbnail',
              'thumbnail': {'@type': 'inputFileLocal', 'path': info.thumbnail},
              'width': info.thumbnailWidth,
              'height': info.thumbnailHeight,
            },
          'width': info.width,
          'height': info.height,
          'duration': info.duration,
          'supports_streaming': true,
        },
        'caption': cap,
      },
      _ => {
        '@type': 'inputMessageDocument',
        'document': {'@type': 'inputDocument', 'document': file},
        'caption': cap,
      },
    };
  }

  /// Sends [contents] together. Two to ten items of the same family (photos / videos,
  /// or files) go out as one album; anything else is sent one by one.
  Future<void> sendMedia(List<Json> contents, {int? replyToId, SendWhen when = SendWhen.now}) async {
    final options = {..._topic, ...when.withoutEffect.params};
    final first = {..._topic, ...when.params};
    bool visual(Json c) => c.type == 'inputMessagePhoto' || c.type == 'inputMessageVideo';
    final sameFamily = contents.every(visual) || contents.every((c) => c.type == 'inputMessageDocument');
    if (contents.length > 1 && sameFamily) {
      for (var i = 0; i < contents.length; i += 10) {
        final chunk = contents.sublist(i, i + 10 > contents.length ? contents.length : i + 10);
        if (chunk.length == 1) {
          await _send('sendMessage', {'chat_id': chatId, ...(i == 0 ? first : options), 'input_message_content': chunk.first});
        } else {
          await _send('sendMessageAlbum', {
            'chat_id': chatId,
            if (i == 0) ..._replyTo(replyToId),
            ...(i == 0 ? first : options),
            'input_message_contents': chunk,
          });
        }
      }
      return;
    }
    for (var i = 0; i < contents.length; i++) {
      await _send('sendMessage', {'chat_id': chatId, if (i == 0) ..._replyTo(replyToId), ...(i == 0 ? first : options), 'input_message_content': contents[i]});
    }
  }

  Future<void> sendVoice(String path, int duration, Uint8List waveform, {int? replyToId}) => _send('sendMessage', {
    'chat_id': chatId,
    ..._topic,
    ..._replyTo(replyToId),
    'input_message_content': {
      '@type': 'inputMessageVoiceNote',
      'voice_note': {
        '@type': 'inputVoiceNote',
        'voice_note': {'@type': 'inputFileLocal', 'path': path},
        'duration': duration,
        'waveform': base64Encode(waveform),
      },
    },
  });

  /// [sticker] is a TDLib `sticker` object (from a set or a received message).
  Future<void> sendSticker(Json sticker, {int? replyToId}) => _send('sendMessage', {
    'chat_id': chatId,
    ..._topic,
    ..._replyTo(replyToId),
    'input_message_content': {
      '@type': 'inputMessageSticker',
      'sticker': {
        '@type': 'inputSticker',
        'sticker': {'@type': 'inputFileId', 'id': sticker.o('sticker')?.i('id') ?? 0},
        'width': sticker.i('width'),
        'height': sticker.i('height'),
      },
      'emoji': sticker.s('emoji'),
    },
  });

  /// Sends a GIF: a search result through the bot that found it (not named on
  /// the message, as in the official apps), a saved one as itself. Either way it
  /// is kept first among the saved GIFs afterwards.
  Future<void> sendGif(GifPick gif, {int? replyToId}) async {
    if (gif.queryId != null) {
      await _send('sendInlineQueryResultMessage', {
        'chat_id': chatId,
        ..._topic,
        ..._replyTo(replyToId),
        'query_id': gif.queryId,
        'result_id': gif.resultId,
        'hide_via_bot': true,
      });
    } else {
      final a = gif.animation;
      await _send('sendMessage', {
        'chat_id': chatId,
        ..._topic,
        ..._replyTo(replyToId),
        'input_message_content': {
          '@type': 'inputMessageAnimation',
          'animation': {
            '@type': 'inputAnimation',
            'animation': {'@type': 'inputFileId', 'id': gif.fileId},
            'duration': a.i('duration'),
            'width': a.i('width'),
            'height': a.i('height'),
          },
        },
      });
    }
    if (gif.savable && !isSecretChat(chat ?? const {})) saveGif(session, gif).ignore();
  }

  /// Turns a voice note into text. Premium accounts use Telegram's recognizer (the
  /// result arrives as a content update); everyone else uses the on-device one.
  /// Calling it again for a transcribed message hides the transcript.
  Future<void> transcribe(Json message, String locale) async {
    final id = message.i('id');
    if (transcribing.contains(id)) return;
    if (transcripts.remove(id) != null) {
      _notify();
      return;
    }
    transcribing.add(id);
    _notify();
    try {
      if (session.users.myUser?.b('is_premium') ?? false) {
        await session.send('recognizeSpeech', {'chat_id': chatId, 'message_id': id});
        return;
      }
      final file = message.o('content')?.o('voice_note')?.o('voice');
      final path = file == null ? null : await session.files.downloadAndWait(file);
      if (path == null) throw StateError(tr('语音文件还没有下载完成'));
      final text = await transcribeAudio(await opusAsCaf(path), locale);
      transcripts[id] = text.trim().isEmpty ? tr('（没有识别出文字）') : text.trim();
    } finally {
      transcribing.remove(id);
      _notify();
    }
  }

  Future<void> delete(List<int> ids, {required bool revoke}) async {
    final real = addon?.onDelete(ids) ?? ids;
    if (real.isEmpty) return;
    session.addon?.onRemoving(chatId, real);
    await session.send('deleteMessages', {'chat_id': chatId, 'message_ids': real, 'revoke': revoke});
  }

  /// Sends copies of [messages] (oldest first) to [targetChatId], for content that
  /// can't be forwarded because it is restricted: texts as they are, files
  /// downloaded and uploaded again. Photos and videos sent together stay together.
  /// Returns how many could not be copied.
  Future<int> sendCopiesTo(int targetChatId, List<Json> messages) async {
    var failed = 0;
    final groups = <(String, List<Json>)>[];
    for (final m in messages) {
      final content = await copyContent(m, (file, name) async {
        final path = await session.files.downloadAndWait(file, priority: 32);
        return path == null ? null : freshCopy(path, name);
      });
      if (content == null) {
        failed++;
        continue;
      }
      final album = m.s('media_album_id');
      final visual = content.type == 'inputMessagePhoto' || content.type == 'inputMessageVideo';
      if (visual && album.isNotEmpty && album != '0' && groups.isNotEmpty && groups.last.$1 == album && groups.last.$2.length < 10) {
        groups.last.$2.add(content);
      } else {
        groups.add((visual ? album : '', [content]));
      }
    }
    for (final (_, contents) in groups) {
      if (contents.length == 1) {
        await session.send('sendMessage', {'chat_id': targetChatId, 'input_message_content': contents.first});
      } else {
        await session.send('sendMessageAlbum', {'chat_id': targetChatId, 'input_message_contents': contents});
      }
    }
    return failed;
  }

  Future<void> forwardTo(int targetChatId, List<int> ids) =>
      session.send('forwardMessages', {'chat_id': targetChatId, 'from_chat_id': chatId, 'message_ids': ids, 'send_copy': false, 'remove_caption': false});

  Future<void> toggleReaction(Json message, String emoji) => toggleReactionType(message, {'@type': 'reactionTypeEmoji', 'emoji': emoji});

  /// Adds the reaction of [type] (TDLib's `ReactionType`), or takes it back if it is this account's.
  Future<void> toggleReactionType(Json message, Json type) async {
    final reactions = message.o('interaction_info')?.o('reactions')?.l('reactions') ?? const <Json>[];
    bool same(Json? t) =>
        t?.type == type.type &&
        (type.type == 'reactionTypeCustomEmoji' ? t!.i('custom_emoji_id') == type.i('custom_emoji_id') : t!.s('emoji') == type.s('emoji'));
    final chosen = reactions.any((r) => r.b('is_chosen') && same(r.o('type')));
    final params = {'chat_id': chatId, 'message_id': message.i('id'), 'reaction_type': type};
    if (chosen) {
      await session.send('removeMessageReaction', params);
    } else {
      await session.send('addMessageReaction', {...params, 'is_big': false, 'update_recent_reactions': true});
    }
  }

  void saveDraft(String text, {int? replyToId}) {
    session.post('setChatDraftMessage', {
      'chat_id': chatId,
      ..._topic,
      'draft_message': text.trim().isEmpty
          ? null
          : {
              '@type': 'draftMessage',
              if (replyToId != null) 'reply_to': {'@type': 'inputMessageReplyToMessage', 'message_id': replyToId},
              'content': {
                '@type': 'draftMessageContentText',
                'text': {'@type': 'formattedText', 'text': text, 'entities': <dynamic>[]},
              },
            },
    });
  }

  void sendTyping() {
    session.post('sendChatAction', {
      'chat_id': chatId,
      ..._topic,
      'action': {'@type': 'chatActionTyping'},
    });
  }
}

/// How a message goes out: now (silently, with [silent]), or held by Telegram
/// until [at], or until the other side is next online.
class SendWhen {
  const SendWhen({this.silent = false, this.at, this.whenOnline = false, this.effectId = 0});

  static const now = SendWhen();

  final bool silent;
  final DateTime? at;
  final bool whenOnline;

  /// A message effect (消息特效) to send with; 0 for none. Private chats only.
  final int effectId;

  bool get scheduled => at != null || whenOnline;

  /// The same, without the effect: for the messages after the first of several.
  SendWhen get withoutEffect => effectId == 0 ? this : SendWhen(silent: silent, at: at, whenOnline: whenOnline);

  /// What goes into a send request for it.
  Json get params => !silent && !scheduled && effectId == 0
      ? const {}
      : {
          'options': {
            '@type': 'messageSendOptions',
            if (silent) 'disable_notification': true,
            if (effectId != 0) 'effect_id': '$effectId',
            if (at != null)
              'scheduling_state': {'@type': 'messageSchedulingStateSendAtDate', 'send_date': at!.millisecondsSinceEpoch ~/ 1000, 'repeat_period': 0}
            else if (whenOnline)
              'scheduling_state': {'@type': 'messageSchedulingStateSendWhenOnline'},
          },
        };
}
