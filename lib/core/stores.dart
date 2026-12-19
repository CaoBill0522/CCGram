import 'dart:async';

import 'package:flutter/foundation.dart';

import '../td/td_client.dart';
import '../td/td_json.dart';
import 'notifiers.dart';
import '../l10n/l10n.dart';

/// Users, groups and their "full info" objects.
class UserStore {
  UserStore(this._client);

  final TdClient _client;
  final Map<int, Json> users = {};
  final Map<int, Json> basicGroups = {};
  final Map<int, Json> supergroups = {};
  final Map<int, Json> userFull = {};
  final Map<int, Json> basicGroupFull = {};
  final Map<int, Json> supergroupFull = {};

  /// `secretChat` objects by secret chat id (state: pending / ready / closed).
  final Map<int, Json> secretChats = {};
  final secretPulse = Pulse();
  final _userPulse = KeyedNotifier<int>();
  final _groupPulse = KeyedNotifier<int>();

  int myId = 0;
  final me = Pulse();

  /// Fires when someone is added to or removed from the contact list.
  final contactsChanged = Pulse();

  /// The account chose to see 18+ media uncovered (option
  /// ignore_sensitive_content_restrictions, set in other apps).
  bool showsSensitiveContent = false;

  Listenable userListenable(int id) => _userPulse.of(id);
  Listenable groupListenable(int id) => _groupPulse.of(id);

  Json? get myUser => users[myId];

  void handle(Json u) {
    switch (u.type) {
      case 'updateSecretChat':
        final sc = u.o('secret_chat')!;
        secretChats[sc.i('id')] = sc;
        secretPulse.pulse();
      case 'updateUser':
        final user = u.o('user')!;
        final wasContact = users[user.i('id')]?.b('is_contact');
        users[user.i('id')] = user;
        _userPulse.notify(user.i('id'));
        if (wasContact != null && wasContact != user.b('is_contact')) contactsChanged.pulse();
        if (user.i('id') == myId) me.pulse();
      case 'updateUserStatus':
        final user = users[u.i('user_id')];
        if (user != null) {
          user['status'] = u['status'];
          _userPulse.notify(u.i('user_id'));
        }
      case 'updateBasicGroup':
        final g = u.o('basic_group')!;
        basicGroups[g.i('id')] = g;
        _groupPulse.notify(g.i('id'));
      case 'updateSupergroup':
        final g = u.o('supergroup')!;
        supergroups[g.i('id')] = g;
        _groupPulse.notify(g.i('id'));
      case 'updateUserFullInfo':
        userFull[u.i('user_id')] = u.o('user_full_info')!;
        _userPulse.notify(u.i('user_id'));
      case 'updateBasicGroupFullInfo':
        basicGroupFull[u.i('basic_group_id')] = u.o('basic_group_full_info')!;
        _groupPulse.notify(u.i('basic_group_id'));
      case 'updateSupergroupFullInfo':
        supergroupFull[u.i('supergroup_id')] = u.o('supergroup_full_info')!;
        _groupPulse.notify(u.i('supergroup_id'));
      case 'updateOption':
        if (u.s('name') == 'my_id') {
          myId = u.o('value')?.i('value') ?? 0;
          me.pulse();
        }
        if (u.s('name') == 'ignore_sensitive_content_restrictions') showsSensitiveContent = u.o('value')?.b('value') ?? false;
    }
  }

  bool _loadingMe = false;

  /// Makes sure the account's own user object is known. TDLib announces `my_id`
  /// early, but the user itself can arrive much later for an account that is running
  /// in the background, which left other accounts without a name or photo.
  Future<void> ensureMe() async {
    if (myUser != null || _loadingMe) return;
    _loadingMe = true;
    try {
      final u = await _client.send('getMe');
      users[u.i('id')] = u;
      myId = u.i('id');
      _userPulse.notify(myId);
      me.pulse();
    } catch (_) {
      // Not signed in yet, or offline: the next authorization or user update retries.
    } finally {
      _loadingMe = false;
    }
  }

  Future<Json?> loadUserFull(int id) async {
    try {
      final r = await _client.send('getUserFullInfo', {'user_id': id});
      userFull[id] = r;
      return r;
    } catch (_) {
      return userFull[id];
    }
  }

  Future<Json?> loadSupergroupFull(int id) async {
    try {
      final r = await _client.send('getSupergroupFullInfo', {'supergroup_id': id});
      supergroupFull[id] = r;
      return r;
    } catch (_) {
      return supergroupFull[id];
    }
  }

  Future<Json?> loadBasicGroupFull(int id) async {
    try {
      final r = await _client.send('getBasicGroupFullInfo', {'basic_group_id': id});
      basicGroupFull[id] = r;
      return r;
    } catch (_) {
      return basicGroupFull[id];
    }
  }
}

/// Identifies one of TDLib's chat lists: main, archive, or a folder.
class ChatListKey {
  const ChatListKey.main() : kind = 'chatListMain', folderId = 0;
  const ChatListKey.archive() : kind = 'chatListArchive', folderId = 0;
  const ChatListKey.folder(this.folderId) : kind = 'chatListFolder';

  factory ChatListKey.fromJson(Json j) => switch (j.type) {
    'chatListArchive' => const ChatListKey.archive(),
    'chatListFolder' => ChatListKey.folder(j.i('chat_folder_id')),
    _ => const ChatListKey.main(),
  };

  final String kind;
  final int folderId;

  Json toJson() => {'@type': kind, if (kind == 'chatListFolder') 'chat_folder_id': folderId};

  @override
  bool operator ==(Object other) => other is ChatListKey && other.kind == kind && other.folderId == folderId;

  @override
  int get hashCode => Object.hash(kind, folderId);
}

class _ListState {
  final Pulse pulse = Pulse();
  List<int> ordered = const [];
  bool dirty = true;
  bool loading = false;
  bool allLoaded = false;
  int unreadChats = 0;
  int unreadUnmutedChats = 0;
  int unreadMessages = 0;
}

class TypingEntry {
  TypingEntry(this.senderId, this.action, this.expires);
  final int senderId;
  final String action;
  final DateTime expires;
}

/// A build's own account of how far chats have been read (see addons.dart), laid
/// over Telegram's.
abstract class ReadOverlay {
  /// Whether it has anything to say at the moment.
  bool get active;

  /// The chats it may show differently from Telegram.
  Iterable<int> get chatIds;

  /// What to show for chat [chatId], given Telegram's numbers for it.
  ({int unread, int lastRead, int mentions}) show(int chatId, {required int unread, required int lastRead, required int mentions, required int lastMessageId});
}

/// All known chats plus the ordering of every chat list.
class ChatStore {
  ChatStore(this._client);

  final TdClient _client;
  final Map<int, Json> chats = {};
  final _chatPulse = KeyedNotifier<int>();
  final Map<ChatListKey, _ListState> _lists = {};
  final Map<int, List<TypingEntry>> _typing = {};

  /// `chatFolderInfo` objects in display order.
  List<Json> folders = const [];
  int mainListPosition = 0;
  final foldersPulse = Pulse();

  /// Default mute duration per scope ('private' / 'group' / 'channel').
  final Map<String, int> scopeMuteFor = {};

  /// Whether notifications of each scope may show the message text.
  final Map<String, bool> scopeShowPreview = {};

  String connectionState = 'connectionStateConnecting';
  final connectionPulse = Pulse();

  Timer? _flushTimer;

  /// A build's own account of what has been read; none in this repository.
  ReadOverlay? readOverlay;

  // Telegram's own numbers. `unread_count`, `last_read_inbox_message_id` and
  // `unread_mention_count` hold what the app shows, which is the same unless
  // [readOverlay] says otherwise.
  static const _serverUnread = 'ccgram_server_unread_count';
  static const _serverLastRead = 'ccgram_server_last_read_inbox_message_id';
  static const _serverMentions = 'ccgram_server_unread_mention_count';

  /// Telegram's own read position of [chat], and how many it counts as unread.
  static int serverLastRead(Json chat) => chat.i(_serverLastRead);
  static int serverUnread(Json chat) => chat.i(_serverUnread);

  static void _keepServerRead(Json chat) {
    chat[_serverUnread] = chat.i('unread_count');
    chat[_serverLastRead] = chat.i('last_read_inbox_message_id');
    chat[_serverMentions] = chat.i('unread_mention_count');
  }

  /// Fills in what the app shows as unread for [chat]: Telegram's numbers, as
  /// [readOverlay] sees them if there is one.
  void _showRead(Json chat) {
    final shown = readOverlay?.show(
      chat.i('id'),
      unread: chat.i(_serverUnread),
      lastRead: chat.i(_serverLastRead),
      mentions: chat.i(_serverMentions),
      lastMessageId: chat.o('last_message')?.i('id') ?? 0,
    );
    chat['unread_count'] = shown?.unread ?? chat.i(_serverUnread);
    chat['last_read_inbox_message_id'] = shown?.lastRead ?? chat.i(_serverLastRead);
    chat['unread_mention_count'] = shown?.mentions ?? chat.i(_serverMentions);
  }

  /// Re-derives what chat [chatId] shows as unread, or every chat with none given,
  /// after [readOverlay] changed its mind.
  void refreshRead([int? chatId]) {
    if (chatId != null) {
      final chat = chats[chatId];
      if (chat == null) return;
      _showRead(chat);
      _chatPulse.notify(chatId);
    } else {
      for (final chat in chats.values) {
        final before = chat.i('unread_count');
        _showRead(chat);
        if (chat.i('unread_count') != before) _chatPulse.notify(chat.i('id'));
      }
    }
    _pulseLists();
  }

  void _pulseLists() {
    for (final st in _lists.values) {
      st.pulse.pulse();
    }
    foldersPulse.pulse();
  }

  Listenable chatListenable(int id) => _chatPulse.of(id);
  Listenable listListenable(ChatListKey key) => _state(key).pulse;

  _ListState _state(ChatListKey key) => _lists.putIfAbsent(key, _ListState.new);

  Json? operator [](int id) => chats[id];

  List<int> ordered(ChatListKey key) {
    final st = _state(key);
    if (st.dirty) {
      st.ordered = _computeOrder(key);
      st.dirty = false;
    }
    return st.ordered;
  }

  bool isLoading(ChatListKey key) => _state(key).loading;
  bool allLoaded(ChatListKey key) => _state(key).allLoaded;

  /// Chats with unread messages in [key]'s list; muted ones only when
  /// [includeMuted] (as the badge counts them, 头像与列表 in CCGram 特性).
  int unreadChats(ChatListKey key, {bool includeMuted = true}) {
    final st = _state(key);
    final total = includeMuted ? st.unreadChats : st.unreadUnmutedChats;
    final marks = readOverlay;
    if (marks == null || !marks.active) return total;
    // Telegram still counts the chats that the overlay shows as read.
    var hidden = 0;
    for (final id in marks.chatIds) {
      final c = chats[id];
      if (c == null || positionIn(c, key) == null || (!includeMuted && isMuted(c))) continue;
      if (c.i(_serverUnread) > 0 && c.i('unread_count') == 0 && !c.b('is_marked_as_unread')) hidden++;
    }
    return hidden >= total ? 0 : total - hidden;
  }

  int unreadMessages(ChatListKey key) => _state(key).unreadMessages;

  /// Whether [chat]'s notifications are off, by its own setting or its kind's default.
  bool isMuted(Json chat) {
    final n = chat.o('notification_settings');
    if (n == null) return false;
    if (n.b('use_default_mute_for')) {
      final type = chat.o('type');
      final scope = switch (type?.type) {
        'chatTypePrivate' || 'chatTypeSecret' => 'private',
        'chatTypeSupergroup' when type!.b('is_channel') => 'channel',
        _ => 'group',
      };
      return (scopeMuteFor[scope] ?? 0) > 0;
    }
    return n.i('mute_for') > 0;
  }

  Json? positionIn(Json chat, ChatListKey key) {
    for (final p in chat.l('positions')) {
      final list = p.o('list');
      if (list != null && ChatListKey.fromJson(list) == key) return p;
    }
    return null;
  }

  List<int> _computeOrder(ChatListKey key) {
    final entries = <(int, int)>[];
    for (final chat in chats.values) {
      final p = positionIn(chat, key);
      if (p == null) continue;
      final order = p.i('order');
      if (order != 0) entries.add((order, chat.i('id')));
    }
    entries.sort((a, b) {
      final c = b.$1.compareTo(a.$1);
      return c != 0 ? c : b.$2.compareTo(a.$2);
    });
    return [for (final e in entries) e.$2];
  }

  void _markAllDirty() {
    for (final st in _lists.values) {
      st.dirty = true;
    }
    // Coalesce bursts of position updates (startup sends hundreds) into one rebuild.
    _flushTimer ??= Timer(const Duration(milliseconds: 40), () {
      _flushTimer = null;
      for (final st in _lists.values) {
        st.pulse.pulse();
      }
    });
  }

  void _setPositions(Json chat, List<Json> positions) {
    if (positions.isEmpty) return;
    final current = chat.l('positions').toList();
    for (final p in positions) {
      final key = ChatListKey.fromJson(p.o('list') ?? const {});
      current.removeWhere((e) => ChatListKey.fromJson(e.o('list') ?? const {}) == key);
      if (p.i('order') != 0) current.add(p);
    }
    chat['positions'] = current;
    _markAllDirty();
  }

  void handle(Json u) {
    switch (u.type) {
      case 'updateNewChat':
        final chat = u.o('chat')!;
        _keepServerRead(chat);
        _showRead(chat);
        chats[chat.i('id')] = chat;
        _chatPulse.notify(chat.i('id'));
        if (chat.l('positions').isNotEmpty) _markAllDirty();
      case 'updateChatTitle':
        _patch(u, (c) => c['title'] = u['title']);
      case 'updateChatPhoto':
        _patch(u, (c) => c['photo'] = u['photo']);
      case 'updateChatPermissions':
        _patch(u, (c) => c['permissions'] = u['permissions']);
      case 'updateChatLastMessage':
        _patch(u, (c) {
          c['last_message'] = u['last_message'];
          _setPositions(c, u.l('positions'));
          _showRead(c);
        });
      case 'updateChatPosition':
        _patch(u, (c) => _setPositions(c, [u.o('position')!]));
      case 'updateChatDraftMessage':
        _patch(u, (c) {
          c['draft_message'] = u['draft_message'];
          _setPositions(c, u.l('positions'));
        });
      case 'updateChatReadInbox':
        _patch(u, (c) {
          c[_serverLastRead] = u['last_read_inbox_message_id'];
          c[_serverUnread] = u['unread_count'];
          _showRead(c);
        });
        // The count of unread chats is corrected by the overlay, which may just have changed.
        if (readOverlay?.active ?? false) _pulseLists();
      case 'updateChatReadOutbox':
        _patch(u, (c) => c['last_read_outbox_message_id'] = u['last_read_outbox_message_id']);
      case 'updateChatUnreadMentionCount':
      case 'updateMessageMentionRead':
        _patch(u, (c) {
          c[_serverMentions] = u['unread_mention_count'];
          _showRead(c);
        });
      case 'updateChatUnreadReactionCount':
        _patch(u, (c) => c['unread_reaction_count'] = u['unread_reaction_count']);
      case 'updateChatNotificationSettings':
        _patch(u, (c) => c['notification_settings'] = u['notification_settings']);
      case 'updateChatMessageAutoDeleteTime':
        _patch(u, (c) => c['message_auto_delete_time'] = u['message_auto_delete_time']);
      case 'updateChatIsMarkedAsUnread':
        _patch(u, (c) => c['is_marked_as_unread'] = u['is_marked_as_unread']);
      case 'updateChatAvailableReactions':
        _patch(u, (c) => c['available_reactions'] = u['available_reactions']);
      case 'updateChatActionBar':
        _patch(u, (c) => c['action_bar'] = u['action_bar']);
      case 'updateChatMessageSender':
        _patch(u, (c) => c['message_sender_id'] = u['message_sender_id']);
      case 'updateChatHasProtectedContent':
        _patch(u, (c) => c['has_protected_content'] = u['has_protected_content']);
      case 'updateChatReplyMarkup':
        // The message comes along, so the keyboard needs no fetching.
        _patch(u, (c) {
          c['reply_markup_message_id'] = u.o('reply_markup_message')?.i('id') ?? 0;
          c['ccgram_reply_markup'] = u['reply_markup_message'];
        });
      case 'updateChatEmojiStatus':
        _patch(u, (c) => c['emoji_status'] = u['emoji_status']);
      case 'updateChatViewAsTopics':
        _patch(u, (c) => c['view_as_topics'] = u['view_as_topics']);
      case 'updateChatVideoChat':
        _patch(u, (c) => c['video_chat'] = u['video_chat']);
      case 'updateChatTheme':
        _patch(u, (c) => c['theme'] = u['theme']);
      case 'updateChatHasScheduledMessages':
        _patch(u, (c) => c['has_scheduled_messages'] = u['has_scheduled_messages']);
      case 'updateChatPendingJoinRequests':
        _patch(u, (c) => c['pending_join_requests'] = u['pending_join_requests']);
      case 'updateChatBlockList':
        _patch(u, (c) => c['block_list'] = u['block_list']);
      case 'updateChatFolders':
        folders = u.l('chat_folders');
        mainListPosition = u.i('main_chat_list_position');
        foldersPulse.pulse();
      case 'updateUnreadChatCount':
        final st = _state(ChatListKey.fromJson(u.o('chat_list') ?? const {}));
        st.unreadChats = u.i('unread_count');
        st.unreadUnmutedChats = u.i('unread_unmuted_count');
        st.pulse.pulse();
        foldersPulse.pulse();
      case 'updateUnreadMessageCount':
        final st = _state(ChatListKey.fromJson(u.o('chat_list') ?? const {}));
        st.unreadMessages = u.i('unread_count');
        st.pulse.pulse();
      case 'updateConnectionState':
        connectionState = u.o('state')?.type ?? connectionState;
        connectionPulse.pulse();
      case 'updateChatAction':
        _onChatAction(u);
      case 'updateScopeNotificationSettings':
        final scope = switch (u.o('scope')?.type) {
          'notificationSettingsScopePrivateChats' => 'private',
          'notificationSettingsScopeChannelChats' => 'channel',
          _ => 'group',
        };
        scopeMuteFor[scope] = u.o('notification_settings')?.i('mute_for') ?? 0;
        scopeShowPreview[scope] = u.o('notification_settings')?.b('show_preview') ?? true;
        _markAllDirty();
    }
  }

  void _patch(Json u, void Function(Json chat) apply) {
    final id = u.i('chat_id');
    final chat = chats[id];
    if (chat == null) return;
    apply(chat);
    _chatPulse.notify(id);
  }

  void _onChatAction(Json u) {
    final chatId = u.i('chat_id');
    final sender = u.o('sender_id');
    final senderId = sender == null ? 0 : (sender.type == 'messageSenderUser' ? sender.i('user_id') : sender.i('chat_id'));
    final action = u.o('action')?.type ?? 'chatActionCancel';
    final list = _typing.putIfAbsent(chatId, () => []);
    list.removeWhere((e) => e.senderId == senderId);
    if (action != 'chatActionCancel') {
      list.add(TypingEntry(senderId, action, DateTime.now().add(const Duration(seconds: 6))));
      Timer(const Duration(seconds: 6, milliseconds: 100), () => _chatPulse.notify(chatId));
    }
    _chatPulse.notify(chatId);
  }

  List<TypingEntry> typingIn(int chatId) {
    final list = _typing[chatId];
    if (list == null) return const [];
    final now = DateTime.now();
    list.removeWhere((e) => e.expires.isBefore(now));
    return list;
  }

  /// Asks TDLib for the next page of [key]. TDLib answers with 404 once everything is loaded.
  Future<void> loadMore(ChatListKey key, {int limit = 40}) async {
    final st = _state(key);
    if (st.loading || st.allLoaded) return;
    st.loading = true;
    st.pulse.pulse();
    try {
      await _client.send('loadChats', {'chat_list': key.toJson(), 'limit': limit});
    } on TdError catch (e) {
      if (e.code == 404) st.allLoaded = true;
    } finally {
      st.loading = false;
      st.dirty = true;
      st.pulse.pulse();
    }
  }

  Future<Json?> ensure(int chatId) async {
    final c = chats[chatId];
    if (c != null) return c;
    try {
      await _client.send('getChat', {'chat_id': chatId});
    } catch (_) {}
    return chats[chatId];
  }
}

/// Tracks download state of TDLib files.
class FileStore {
  FileStore(this._client);

  final TdClient _client;
  final Map<int, Json> files = {};
  final _pulse = KeyedNotifier<int>();

  Listenable listenable(int id) => _pulse.of(id);

  void handle(Json u) {
    if (u.type != 'updateFile') return;
    final f = u.o('file')!;
    files[f.i('id')] = f;
    _pulse.notify(f.i('id'));
  }

  /// "限速中" after a download's (upload's) progress, while Telegram is slowing it.
  String limitedMark({bool upload = false}) => (upload ? uploadLimited : downloadLimited) ? tr(' · Telegram 限速中') : '';

  // ---- Telegram's speed limit for accounts without Premium ----
  // The servers enforce it (they make TDLib wait between parts); the app can only
  // say so.

  DateTime? _downloadLimitedAt;
  DateTime? _uploadLimitedAt;

  /// How many times faster Premium would be (TDLib's premium_*_speedup options).
  int downloadSpeedup = 0;
  int uploadSpeedup = 0;

  /// Each time Telegram says it is slowing this account down: true for uploads.
  final speedLimited = ValueNotifier<bool?>(null);

  static const _limitShownFor = Duration(minutes: 10);

  /// Telegram slowed downloads (uploads) down in the last few minutes.
  bool get downloadLimited => _recent(_downloadLimitedAt);
  bool get uploadLimited => _recent(_uploadLimitedAt);

  bool _recent(DateTime? at) => at != null && DateTime.now().difference(at) < _limitShownFor;

  void onSpeedLimit(Json u, {DateTime? now}) {
    final upload = u.b('is_upload');
    final at = now ?? DateTime.now();
    upload ? _uploadLimitedAt = at : _downloadLimitedAt = at;
    // Told again even when it is the same kind as last time.
    speedLimited.value = null;
    speedLimited.value = upload;
  }

  void onOption(Json u) {
    final value = u.o('value')?.i('value') ?? 0;
    switch (u.s('name')) {
      case 'premium_download_speedup':
        downloadSpeedup = value;
      case 'premium_upload_speedup':
        uploadSpeedup = value;
    }
  }

  /// The freshest known state of [file].
  Json resolve(Json file) => files[file.i('id')] ?? file;

  String? pathOf(Json? file) {
    if (file == null) return null;
    final local = resolve(file).o('local');
    if (local == null || !local.b('is_downloading_completed')) return null;
    final path = local.s('path');
    return path.isEmpty ? null : path;
  }

  bool isDownloading(Json file) => resolve(file).o('local')?.b('is_downloading_active') ?? false;

  double progress(Json file) {
    final f = resolve(file);
    final total = f.i('size') > 0 ? f.i('size') : f.i('expected_size');
    if (total <= 0) return 0;
    return ((f.o('local')?.i('downloaded_size') ?? 0) / total).clamp(0.0, 1.0);
  }

  /// 0..1 while [file] is being uploaded, null when it is not.
  double? uploadProgress(Json? file) {
    if (file == null) return null;
    final f = resolve(file);
    final remote = f.o('remote');
    if (remote == null || !remote.b('is_uploading_active')) return null;
    final total = f.i('size') > 0 ? f.i('size') : f.i('expected_size');
    return total <= 0 ? 0 : (remote.i('uploaded_size') / total).clamp(0.0, 1.0);
  }

  void download(Json file, {int priority = 8}) {
    final f = resolve(file);
    final local = f.o('local');
    if (local == null || local.b('is_downloading_completed') || local.b('is_downloading_active')) return;
    if (!local.b('can_be_downloaded')) return;
    _client.post('downloadFile', {'file_id': f.i('id'), 'priority': priority, 'offset': 0, 'limit': 0, 'synchronous': false});
  }

  /// Downloads [file] and completes with its local path (null on failure).
  Future<String?> downloadAndWait(Json file, {int priority = 16}) async {
    final existing = pathOf(file);
    if (existing != null) return existing;
    try {
      final r = await _client.send('downloadFile', {'file_id': file.i('id'), 'priority': priority, 'offset': 0, 'limit': 0, 'synchronous': true});
      files[r.i('id')] = r;
      _pulse.notify(r.i('id'));
      return pathOf(r);
    } catch (_) {
      return null;
    }
  }

  void cancel(Json file) {
    _client.post('cancelDownloadFile', {'file_id': file.i('id'), 'only_if_pending': false});
  }
}

/// Why a download (upload) is slow, for the toast when Telegram starts limiting it.
String speedLimitNotice({required bool upload, int speedup = 0}) {
  final what = upload ? tr('上传') : tr('下载');
  final faster = speedup > 1 ? tr('，开通 Premium 约快 {speedup} 倍', {'speedup': speedup}) : tr('，只有开通 Premium 才能解除');
  return tr('Telegram 正在限制{what}速度：没有 Premium 的账号{what}大文件会变慢。这是服务器的限制，App 改不了{faster}。', {'what': what, 'faster': faster});
}
