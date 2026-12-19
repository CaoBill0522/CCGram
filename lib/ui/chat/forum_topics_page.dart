// Groups split into topics (话题): the group opens on its list of topics, each
// of which opens on its own. Topics can be searched, pinned, muted, read,
// closed, renamed, deleted and created, as far as the account may.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/forum_topics.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../../l10n/l10n.dart';
import '../widgets/custom_emoji.dart';
import '../widgets/design.dart';
import '../widgets/td_widgets.dart';
import 'chat_controller.dart';
import 'chat_info_page.dart';
import 'saved_messages_page.dart';
import 'chat_page.dart';
import '../widgets/glass.dart';

/// Whether [chat] is a group split into topics.
bool isForumChat(Session s, Json? chat) {
  final type = chat?.o('type');
  if (type?.type != 'chatTypeSupergroup') return false;
  return s.users.supergroups[type!.i('supergroup_id')]?.b('is_forum') ?? false;
}

/// What a chat opens on: a group with topics on its list of topics, unless
/// the user chose (here or in another app) to see it as one stream.
Widget chatScreen(Session s, int chatId) {
  final chat = s.chats[chatId];
  if (isForumChat(s, chat) && chat!.b('view_as_topics')) return ForumTopicsPage(session: s, chatId: chatId);
  if (chat != null && isSavedMessages(s, chat)) return savedMessagesScreen(s, chatId);
  return ChatPage(session: s, chatId: chatId);
}

/// Opens [topic] (TDLib's `forumTopic`) of [chatId].
void openTopic(BuildContext context, Session s, int chatId, Json topic, {int? focusMessageId, bool replace = false}) {
  final route = MaterialPageRoute<void>(
    builder: (_) => ChatPage(session: s, chatId: chatId, thread: MessageThread.forumTopic(topic), focusMessageId: focusMessageId),
  );
  replace ? Navigator.pushReplacement(context, route) : Navigator.push(context, route);
}

/// Opens the topic [messageId] is in, at that message; the whole group if the
/// topic cannot be found.
Future<void> openMessageInTopic(BuildContext context, Session s, int chatId, int messageId) async {
  Json? topic;
  try {
    final m = await s.send('getMessage', {'chat_id': chatId, 'message_id': messageId});
    final id = forumTopicIdOf(m);
    if (id == 0) {
      if (!s.topics.isLoaded(chatId)) await s.topics.load(chatId);
      topic = s.topics.general(chatId);
    } else {
      topic = s.topics.topic(chatId, id) ?? await s.topics.refresh(chatId, id);
    }
  } catch (_) {}
  if (!context.mounted) return;
  if (topic != null) {
    openTopic(context, s, chatId, topic, focusMessageId: messageId);
  } else {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ChatPage(session: s, chatId: chatId, focusMessageId: messageId),
      ),
    );
  }
}

/// What the account may do with the topics of [chat].
class TopicRights {
  const TopicRights({this.manage = false, this.create = false, this.delete = false});

  /// Rename, close, reopen and pin any topic.
  final bool manage;
  final bool create;
  final bool delete;

  static TopicRights of(Session s, Json? chat) {
    final type = chat?.o('type');
    if (type?.type != 'chatTypeSupergroup') return const TopicRights();
    final status = s.users.supergroups[type!.i('supergroup_id')]?.o('status');
    switch (status?.type) {
      case 'chatMemberStatusCreator':
        return const TopicRights(manage: true, create: true, delete: true);
      case 'chatMemberStatusAdministrator':
        final rights = status!.o('rights');
        final manage = rights?.b('can_manage_topics') ?? false;
        return TopicRights(
          manage: manage,
          create: manage || (chat!.o('permissions')?.b('can_create_topics') ?? false),
          delete: rights?.b('can_delete_messages') ?? false,
        );
      case 'chatMemberStatusMember':
        return TopicRights(create: chat!.o('permissions')?.b('can_create_topics') ?? false);
      case 'chatMemberStatusRestricted':
        return TopicRights(create: status!.o('permissions')?.b('can_create_topics') ?? false);
    }
    return const TopicRights();
  }
}

/// Whether the account may write in a topic: closed ones only for those who
/// run the topics, and whoever opened it.
bool canWriteInTopic(Session s, Json chat, Json? info) =>
    !(info?.b('is_closed') ?? false) || TopicRights.of(s, chat).manage || (info?.b('is_outgoing') ?? false);

/// The colours Telegram offers for a new topic's icon.
const topicColors = [0x6FB9F0, 0xFFD67E, 0xCB86DB, 0x8EEE98, 0xFF93B2, 0xFB6F5F];

/// A topic's icon: its custom emoji, or a speech bubble in its colour with the
/// first letter of its name; a # for General.
class TopicIcon extends StatelessWidget {
  const TopicIcon({super.key, required this.session, required this.info, this.size = 28});

  final Session session;

  /// TDLib's `forumTopicInfo`.
  final Json? info;
  final double size;

  @override
  Widget build(BuildContext context) {
    final info = this.info;
    final scheme = Theme.of(context).colorScheme;
    if (info == null) return SizedBox.square(dimension: size);
    if (info.b('is_general')) {
      return SizedBox.square(
        dimension: size,
        child: Icon(Icons.tag, size: size * 0.86, color: scheme.onSurfaceVariant),
      );
    }
    final icon = info.o('icon');
    final emoji = icon?.i('custom_emoji_id') ?? 0;
    if (emoji != 0) return CustomEmoji(session: session, id: emoji, size: size);
    final rgb = icon?.i('color') ?? topicColors.first;
    final name = info.s('name').trim();
    final letter = name.isEmpty ? '' : String.fromCharCodes([name.runes.first]).toUpperCase();
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.chat_bubble, size: size, color: Color(0xFF000000 | rgb)),
          Padding(
            padding: EdgeInsets.only(bottom: size * 0.08),
            child: Text(
              letter,
              style: TextStyle(color: Colors.white, fontSize: size * 0.42, fontWeight: FontWeight.w700, height: 1),
            ),
          ),
        ],
      ),
    );
  }
}

/// Which topic [message] is in, small, for a group seen as one stream.
class TopicLabel extends StatelessWidget {
  const TopicLabel({super.key, required this.session, required this.message, required this.color});

  final Session session;
  final Json message;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final chatId = message.i('chat_id');
    return ListenableBuilder(
      listenable: session.topics.listenable(chatId),
      builder: (context, _) {
        final info = session.topics.infoOf(message);
        final name = info?.s('name') ?? '';
        if (forumTopicIdOf(message) == 0 && name.isEmpty) {
          // General, before the list is known: what it is called everywhere.
          return Text(
            '# ${tr('常规')}',
            style: TextStyle(color: color, fontSize: 12.5, fontWeight: FontWeight.w500),
          );
        }
        if (name.isEmpty) return const SizedBox.shrink();
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TopicIcon(session: session, info: info, size: 15),
            const SizedBox(width: 3),
            Flexible(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: color, fontSize: 12.5, fontWeight: FontWeight.w500),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Whether a topic's notifications are off: its own setting, or the group's.
bool isTopicMuted(Session s, Json chat, Json topic) {
  final n = topic.o('notification_settings');
  if (n == null || n.b('use_default_mute_for')) return isChatMuted(s, chat);
  return n.i('mute_for') > 0;
}

class ForumTopicsPage extends StatefulWidget {
  const ForumTopicsPage({super.key, required this.session, required this.chatId});

  final Session session;
  final int chatId;

  @override
  State<ForumTopicsPage> createState() => _ForumTopicsPageState();
}

class _ForumTopicsPageState extends State<ForumTopicsPage> {
  final _scroll = ScrollController();
  final _query = TextEditingController();
  bool _searching = false;

  /// Topics found for what is typed in the search field; null while not searching.
  List<Json>? _found;
  Timer? _searchTimer;
  int _searchTurn = 0;

  Session get _s => widget.session;
  int get _chatId => widget.chatId;

  @override
  void initState() {
    super.initState();
    _s.post('openChat', {'chat_id': _chatId});
    _s.openChatIds.add(_chatId);
    _s.topics.load(_chatId);
    _scroll.addListener(_onScroll);
    _query.addListener(_onQuery);
  }

  @override
  void dispose() {
    _s.post('closeChat', {'chat_id': _chatId});
    _s.openChatIds.remove(_chatId);
    _searchTimer?.cancel();
    _scroll.dispose();
    _query.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_found != null) return;
    if (_scroll.position.extentAfter < 600) _s.topics.loadMore(_chatId);
  }

  void _onQuery() {
    _searchTimer?.cancel();
    final q = _query.text.trim();
    if (q.isEmpty) {
      if (_found != null) setState(() => _found = null);
      return;
    }
    _searchTimer = Timer(const Duration(milliseconds: 300), () async {
      final turn = ++_searchTurn;
      try {
        final found = await _s.topics.search(_chatId, q);
        if (mounted && turn == _searchTurn) setState(() => _found = found);
      } catch (e) {
        if (mounted) showSnack(context, describeError(e));
      }
    });
  }

  void _stopSearching() {
    _query.clear();
    setState(() {
      _searching = false;
      _found = null;
    });
  }

  Future<void> _viewAsMessages() async {
    try {
      await _s.send('toggleChatViewAsTopics', {'chat_id': _chatId, 'view_as_topics': false});
    } catch (_) {
      // Only how this account sees it; the stream opens all the same.
    }
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ChatPage(session: _s, chatId: _chatId),
      ),
    );
  }

  Future<void> _create() async {
    final made = await showTopicEditor(context, _s);
    if (made == null || !mounted) return;
    try {
      final info = await _s.send('createForumTopic', {
        'chat_id': _chatId,
        'name': made.name,
        'is_name_implicit': false,
        'icon': {'@type': 'forumTopicIcon', 'color': made.color, 'custom_emoji_id': '0'},
      });
      final topic = await _s.topics.refresh(_chatId, info.i('forum_topic_id'));
      if (topic != null && mounted) openTopic(context, _s, _chatId, topic);
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_s.chats.chatListenable(_chatId), _s.topics.listenable(_chatId)]),
      builder: (context, _) {
        final chat = _s.chats[_chatId];
        if (chat == null) return const Scaffold();
        final rights = TopicRights.of(_s, chat);
        return Scaffold(appBar: _searching ? _searchBar(context) : _appBar(context, chat, rights), body: _body(context, chat));
      },
    );
  }

  PreferredSizeWidget _searchBar(BuildContext context) => FloatingAppBar(
    forceMaterialTransparency: true,
    automaticallyImplyLeading: false,
    titleSpacing: Space.page,
    title: TextField(
      controller: _query,
      autofocus: true,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: tr('搜索话题'),
        prefixIcon: const Icon(Icons.search),
        isDense: true,
        // Bare on the header's glass, as every header's search field is.
        filled: false,
        border: InputBorder.none,
      ),
    ),
    actions: [TextButton(onPressed: _stopSearching, child: Text(tr('取消')))],
  );

  PreferredSizeWidget _appBar(BuildContext context, Json chat, TopicRights rights) {
    final scheme = Theme.of(context).colorScheme;
    final type = chat.o('type');
    final id = type?.i('supergroup_id') ?? 0;
    var count = _s.users.supergroups[id]?.i('member_count') ?? 0;
    if (count == 0) count = _s.users.supergroupFull[id]?.i('member_count') ?? 0;
    // Floating glass, as the chats this leads to and its own search bar are.
    return FloatingAppBar(
      forceMaterialTransparency: true,
      titleSpacing: 0,
      centerTitle: false,
      title: InkWell(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => ChatInfoPage(session: _s, chatId: _chatId),
          ),
        ),
        child: Row(
          children: [
            CapsuleAvatar(
              builder: (size) => ChatAvatarHero(session: _s, chatId: _chatId, size: size),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    chatTitle(_s, chat),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600),
                  ),
                  Text(
                    count == 0 ? tr('话题') : memberCountText(count, channel: false),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        IconButton(icon: const Icon(Icons.search), tooltip: tr('搜索话题'), onPressed: () => setState(() => _searching = true)),
        if (rights.create) IconButton(icon: const Icon(Icons.add_comment_outlined), tooltip: tr('新建话题'), onPressed: _create),
        PopupMenuButton<String>(
          tooltip: tr('更多'),
          onSelected: (v) {
            if (v == 'messages') _viewAsMessages();
          },
          itemBuilder: (context) => [
            PopupMenuItem(
              value: 'messages',
              child: ListTile(leading: const Icon(Icons.view_stream_outlined), title: Text(tr('以消息形式查看')), contentPadding: EdgeInsets.zero),
            ),
          ],
        ),
      ],
    );
  }

  Widget _body(BuildContext context, Json chat) {
    final found = _found;
    final topics = found ?? _s.topics.of(_chatId);
    if (topics.isEmpty) {
      if (found != null) return CenteredMessage(icon: Icons.search_off, title: tr('没有找到话题'));
      if (!_s.topics.isLoaded(_chatId) || _s.topics.hasMore(_chatId)) return const Center(child: CircularProgressIndicator());
      return CenteredMessage(icon: Icons.forum_outlined, title: tr('还没有话题'));
    }
    final list = ListView.builder(
      controller: _scroll,
      itemCount: topics.length,
      itemBuilder: (context, i) => _TopicRow(
        key: ValueKey(topics[i].o('info')?.i('forum_topic_id')),
        session: _s,
        chat: chat,
        topic: topics[i],
        onTap: () => openTopic(context, _s, _chatId, topics[i]),
        onLongPress: () => showTopicMenu(context, _s, chat, topics[i]),
      ),
    );
    if (found != null) return list;
    return RefreshIndicator(onRefresh: () => _s.topics.load(_chatId), child: list);
  }
}

class _TopicRow extends StatelessWidget {
  const _TopicRow({super.key, required this.session, required this.chat, required this.topic, required this.onTap, required this.onLongPress});

  final Session session;
  final Json chat;
  final Json topic;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final info = topic.o('info');
    final last = topic.o('last_message');
    final unread = topic.i('unread_count');
    final muted = isTopicMuted(session, chat, topic);
    final closed = info?.b('is_closed') ?? false;
    final pinned = topic.b('is_pinned');
    final draft = topic.o('draft_message')?.o('content');
    final draftText = draft?.type == 'draftMessageContentText' ? (draft!.o('text')?.s('text') ?? '') : '';

    String prefix = '';
    if (last != null && serviceText(session, last) == null) {
      if (last.b('is_outgoing')) {
        prefix = tr('你：');
      } else {
        final name = senderName(session, last.o('sender_id'));
        if (name.isNotEmpty) prefix = colon(name.split(' ').first, '');
      }
    }
    final base = theme.textTheme.bodyMedium!.copyWith(color: scheme.onSurfaceVariant, height: 1.3);
    final preview = draftText.isNotEmpty
        ? Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: tr('草稿：'),
                  style: TextStyle(color: scheme.error),
                ),
                TextSpan(text: draftText.replaceAll('\n', ' ')),
              ],
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: base,
          )
        : Text.rich(
            TextSpan(
              children: [
                if (prefix.isNotEmpty)
                  TextSpan(
                    text: prefix,
                    style: TextStyle(color: scheme.onSurface.withValues(alpha: 0.85)),
                  ),
                TextSpan(text: messagePreview(session, last)),
              ],
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: base,
          );

    return Material(
      color: pinned ? scheme.surfaceContainerLow : scheme.surface,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.page, 10, Space.page, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: TopicIcon(session: session, info: info, size: 34),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  info?.s('name') ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600, fontSize: 16),
                                ),
                              ),
                              if (closed)
                                Padding(
                                  padding: const EdgeInsets.only(left: 4),
                                  child: Icon(Icons.lock_outline, size: 15, color: scheme.outline),
                                ),
                              if (muted)
                                Padding(
                                  padding: const EdgeInsets.only(left: 3),
                                  child: Icon(Icons.volume_off, size: 14, color: scheme.outline),
                                ),
                            ],
                          ),
                        ),
                        if (last != null)
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Text(
                              formatListDate(last.i('date')),
                              style: theme.textTheme.bodySmall?.copyWith(color: unread > 0 && !muted ? scheme.primary : scheme.outline),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: preview),
                        if (topic.i('unread_mention_count') > 0)
                          Padding(
                            padding: const EdgeInsets.only(left: 4, top: 1),
                            child: CountBadge(color: scheme.primary, foreground: scheme.onPrimary, child: const Text('@')),
                          ),
                        if (unread > 0)
                          Padding(
                            padding: const EdgeInsets.only(left: 4, top: 1),
                            child: CountBadge(
                              color: muted ? scheme.outline : scheme.error,
                              foreground: muted ? scheme.surface : scheme.onError,
                              child: Text(unread > 999 ? '999+' : '$unread'),
                            ),
                          )
                        else if (pinned)
                          Padding(
                            padding: const EdgeInsets.only(left: 4, top: 1),
                            child: Icon(Icons.push_pin, size: 16, color: scheme.outline),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Long-press actions for a topic.
Future<void> showTopicMenu(BuildContext context, Session s, Json chat, Json topic) async {
  final chatId = chat.i('id');
  final info = topic.o('info') ?? const <String, dynamic>{};
  final id = info.i('forum_topic_id');
  final general = info.b('is_general');
  final rights = TopicRights.of(s, chat);
  final own = info.b('is_outgoing');
  final unread = topic.i('unread_count') > 0 || topic.i('unread_mention_count') > 0 || topic.i('unread_reaction_count') > 0;
  final muted = isTopicMuted(s, chat, topic);
  final pinned = topic.b('is_pinned');
  final closed = info.b('is_closed');

  Widget item(BuildContext context, IconData icon, String label, String value, {bool destructive = false}) {
    final color = destructive ? Theme.of(context).colorScheme.error : null;
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(label, style: TextStyle(color: color)),
      onTap: () => Navigator.pop(context, value),
    );
  }

  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: TopicIcon(session: s, info: info, size: 32),
              title: Text(info.s('name'), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            const Divider(),
            if (unread) item(context, Icons.mark_chat_read_outlined, tr('标为已读'), 'read'),
            if (rights.manage) item(context, pinned ? Icons.push_pin_outlined : Icons.push_pin, pinned ? tr('取消置顶') : tr('置顶'), 'pin'),
            item(context, muted ? Icons.volume_up_outlined : Icons.volume_off_outlined, muted ? tr('取消静音') : tr('静音'), 'mute'),
            if (!general && (rights.manage || own))
              item(context, closed ? Icons.lock_open_outlined : Icons.lock_outline, closed ? tr('重新开放话题') : tr('关闭话题'), 'close'),
            if (rights.manage || (own && !general)) item(context, Icons.edit_outlined, tr('编辑话题'), 'edit'),
            item(context, Icons.link, tr('复制链接'), 'link'),
            if (!general && rights.delete) item(context, Icons.delete_outline, tr('删除话题'), 'delete', destructive: true),
          ],
        ),
      ),
    ),
  );
  if (action == null || !context.mounted) return;
  try {
    switch (action) {
      case 'read':
        final last = topic.o('last_message');
        if (last != null) {
          await s.send('viewMessages', {
            'chat_id': chatId,
            'message_ids': [last.i('id')],
            'source': {'@type': 'messageSourceForumTopicHistory'},
            'force_read': true,
          });
        }
        if (topic.i('unread_mention_count') > 0) s.post('readAllForumTopicMentions', {'chat_id': chatId, 'forum_topic_id': id});
        if (topic.i('unread_reaction_count') > 0) s.post('readAllForumTopicReactions', {'chat_id': chatId, 'forum_topic_id': id});
        s.topics.patch(chatId, id, (t) {
          t['unread_count'] = 0;
          t['unread_mention_count'] = 0;
          t['unread_reaction_count'] = 0;
        });
      case 'pin':
        await s.send('toggleForumTopicIsPinned', {'chat_id': chatId, 'forum_topic_id': id, 'is_pinned': !pinned});
        s.topics.patch(chatId, id, (t) => t['is_pinned'] = !pinned);
      case 'mute':
        final settings = {
          ...?topic.o('notification_settings'),
          '@type': 'chatNotificationSettings',
          'use_default_mute_for': false,
          'mute_for': muted ? 0 : 2147483647,
        };
        await s.send('setForumTopicNotificationSettings', {'chat_id': chatId, 'forum_topic_id': id, 'notification_settings': settings});
        s.topics.patch(chatId, id, (t) => t['notification_settings'] = settings);
      case 'close':
        await s.send('toggleForumTopicIsClosed', {'chat_id': chatId, 'forum_topic_id': id, 'is_closed': !closed});
        s.topics.patch(chatId, id, (t) => t.o('info')?['is_closed'] = !closed);
      case 'edit':
        final edited = await showTopicEditor(context, s, name: info.s('name'), color: info.o('icon')?.i('color'));
        if (edited == null || edited.name == info.s('name')) return;
        await s.send('editForumTopic', {
          'chat_id': chatId,
          'forum_topic_id': id,
          'name': edited.name,
          'edit_icon_custom_emoji': false,
          'icon_custom_emoji_id': '0',
        });
        s.topics.patch(chatId, id, (t) => t.o('info')?['name'] = edited.name);
      case 'link':
        final r = await s.send('getForumTopicLink', {'chat_id': chatId, 'forum_topic_id': id});
        await Clipboard.setData(ClipboardData(text: r.s('link')));
        if (context.mounted) showSnack(context, tr('链接已复制'));
      case 'delete':
        final ok = await confirm(context, tr('删除话题「{name}」？', {'name': info.s('name')}), message: tr('话题里的所有消息都会被删除，无法恢复。'), ok: tr('删除'), destructive: true);
        if (!ok) return;
        await s.send('deleteForumTopic', {'chat_id': chatId, 'forum_topic_id': id});
        s.topics.remove(chatId, id);
    }
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
  }
}

/// Asks for a topic's name, and for a new one the colour of its icon.
Future<({String name, int color})?> showTopicEditor(BuildContext context, Session s, {String? name, int? color}) {
  final editing = name != null;
  final field = TextEditingController(text: name ?? '');
  var picked = color ?? topicColors.first;
  return showDialog<({String name, int color})>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final scheme = Theme.of(context).colorScheme;
        final text = field.text.trim();
        return AlertDialog(
          title: Text(editing ? tr('编辑话题') : tr('新建话题')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  TopicIcon(
                    session: s,
                    info: {
                      'name': text,
                      'icon': {'color': picked},
                    },
                    size: 40,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: field,
                      autofocus: true,
                      maxLength: 128,
                      decoration: InputDecoration(hintText: tr('话题名称'), counterText: ''),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              // The colour is chosen once, when the topic is made.
              if (!editing) ...[
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in topicColors)
                      InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => setState(() => picked = c),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: Color(0xFF000000 | c),
                            shape: BoxShape.circle,
                            border: picked == c ? Border.all(color: scheme.onSurface, width: 2.5) : null,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
            FilledButton(
              onPressed: text.isEmpty ? null : () => Navigator.pop(context, (name: text, color: picked)),
              child: Text(editing ? tr('保存') : tr('创建')),
            ),
          ],
        );
      },
    ),
  );
}
