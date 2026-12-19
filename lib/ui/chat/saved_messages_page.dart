// Saved Messages by where they came from (收藏夹按来源分组): one row for one's
// own notes and one for each chat something was saved from, as the official
// apps show it. The whole of Saved Messages can still be seen as one chat.
import 'package:flutter/material.dart';

import '../../core/extras.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../l10n/l10n.dart';
import '../../td/td_json.dart';
import '../widgets/td_widgets.dart';
import 'chat_controller.dart';
import 'chat_page.dart';
import '../widgets/glass.dart';

/// What a Saved Messages topic is called: My Notes, a hidden author, or the
/// chat its messages were saved from.
String savedTopicTitle(Session s, Json topic) {
  final type = topic.o('type');
  return switch (type?.type) {
    'savedMessagesTopicTypeMyNotes' => tr('我的笔记'),
    'savedMessagesTopicTypeAuthorHidden' => tr('隐藏了身份的作者'),
    'savedMessagesTopicTypeSavedFromChat' => switch (s.chats[type!.i('chat_id')]) {
      final chat? => chatTitle(s, chat),
      null => '…',
    },
    _ => '',
  };
}

class SavedTopicAvatar extends StatelessWidget {
  const SavedTopicAvatar({super.key, required this.session, required this.topic, this.size = 48});

  final Session session;
  final Json topic;
  final double size;

  @override
  Widget build(BuildContext context) {
    final type = topic.o('type');
    return switch (type?.type) {
      'savedMessagesTopicTypeSavedFromChat' => ChatAvatar(session: session, chatId: type!.i('chat_id'), size: size),
      'savedMessagesTopicTypeAuthorHidden' => IconAvatar(icon: Icons.person_off_outlined, size: size),
      _ => IconAvatar(
        icon: Icons.bookmark_rounded,
        size: size,
        color: Theme.of(context).colorScheme.primary,
        foreground: Theme.of(context).colorScheme.onPrimary,
      ),
    };
  }
}

/// Opens Saved Messages: by source, or as one chat when the user prefers.
Widget savedMessagesScreen(Session s, int chatId) =>
    Extras.instance.savedAsOneChat ? ChatPage(session: s, chatId: chatId) : SavedMessagesPage(session: s, chatId: chatId);

class SavedMessagesPage extends StatefulWidget {
  const SavedMessagesPage({super.key, required this.session, required this.chatId});

  final Session session;
  final int chatId;

  @override
  State<SavedMessagesPage> createState() => _SavedMessagesPageState();
}

class _SavedMessagesPageState extends State<SavedMessagesPage> {
  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _s.savedTopics.load();
  }

  void _open(Json topic) => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => ChatPage(session: _s, chatId: widget.chatId, thread: MessageThread.savedTopic(topic)),
    ),
  );

  void _asOneChat() {
    Extras.instance.savedAsOneChat = true;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ChatPage(session: _s, chatId: widget.chatId),
      ),
    );
  }

  Future<void> _menu(Json topic) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(topic.b('is_pinned') ? Icons.push_pin : Icons.push_pin_outlined),
              title: Text(topic.b('is_pinned') ? tr('取消置顶') : tr('置顶')),
              onTap: () => Navigator.pop(context, 'pin'),
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.error),
              title: Text(tr('删除这些收藏'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    try {
      if (action == 'pin') {
        await _s.send('toggleSavedMessagesTopicIsPinned', {'saved_messages_topic_id': topic.i('id'), 'is_pinned': !topic.b('is_pinned')});
      } else {
        if (!await confirm(
          context,
          tr('删除从「{name}」收藏的全部消息？', {'name': savedTopicTitle(_s, topic)}),
          message: tr('只是从收藏夹里删掉，原来的聊天不受影响。删掉后不能恢复。'),
          ok: tr('删除'),
          destructive: true,
        )) {
          return;
        }
        await _s.send('deleteSavedMessagesTopicHistory', {'saved_messages_topic_id': topic.i('id')});
      }
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: FloatingAppBar(
        title: Text(tr('收藏夹')),
        actions: [
          PopupMenuButton<String>(
            tooltip: tr('更多'),
            onSelected: (_) => _asOneChat(),
            itemBuilder: (context) => [PopupMenuItem(value: 'chat', child: Text(tr('以消息形式查看')))],
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: _s.savedTopics,
        builder: (context, _) {
          final topics = _s.savedTopics.topics;
          if (topics.isEmpty) {
            return CenteredMessage(icon: Icons.bookmark_outline, title: tr('收藏夹是空的'));
          }
          return ListView.builder(
            itemCount: topics.length,
            itemBuilder: (context, i) {
              final t = topics[i];
              final last = t.o('last_message');
              return ListTile(
                leading: SavedTopicAvatar(session: _s, topic: t),
                title: Row(
                  children: [
                    Expanded(child: Text(savedTopicTitle(_s, t), maxLines: 1, overflow: TextOverflow.ellipsis)),
                    if (last != null) Text(formatListDate(last.i('date')), style: theme.textTheme.bodySmall),
                  ],
                ),
                subtitle: Row(
                  children: [
                    Expanded(child: Text(last == null ? '' : messagePreview(_s, last), maxLines: 2, overflow: TextOverflow.ellipsis)),
                    if (t.b('is_pinned')) Icon(Icons.push_pin, size: 16, color: theme.colorScheme.outline),
                  ],
                ),
                onTap: () => _open(t),
                onLongPress: () => _menu(t),
              );
            },
          );
        },
      ),
    );
  }
}
