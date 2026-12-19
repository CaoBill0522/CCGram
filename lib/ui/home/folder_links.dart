// Shareable folders (分享文件夹): a link to a folder's groups and channels,
// which anyone can add as a folder of their own (t.me/addlist/…).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/session.dart';
import '../../l10n/l10n.dart';
import '../../td/td_json.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';

/// The links of folder [folderId], to make, copy and delete.
class FolderLinksPage extends StatefulWidget {
  const FolderLinksPage({super.key, required this.session, required this.folderId});

  final Session session;
  final int folderId;

  @override
  State<FolderLinksPage> createState() => _FolderLinksPageState();
}

class _FolderLinksPageState extends State<FolderLinksPage> {
  Session get _s => widget.session;
  List<Json>? _links;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await _s.send('getChatFolderInviteLinks', {'chat_folder_id': widget.folderId});
      if (mounted) setState(() => _links = r.l('invite_links'));
    } catch (e) {
      if (!mounted) return;
      setState(() => _links = const []);
      showSnack(context, describeError(e));
    }
  }

  /// A new link for the folder's groups and channels that can be shared.
  Future<void> _create() async {
    try {
      final chats = (await _s.send('getChatsForChatFolderInviteLink', {'chat_folder_id': widget.folderId})).li('chat_ids');
      if (chats.isEmpty) {
        if (mounted) showSnack(context, tr('这个文件夹里没有可以分享的群组或频道'));
        return;
      }
      final link = await _s.send('createChatFolderInviteLink', {'chat_folder_id': widget.folderId, 'name': '', 'chat_ids': chats});
      await Clipboard.setData(ClipboardData(text: link.s('invite_link')));
      if (mounted) showSnack(context, tr('链接已创建并复制'));
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _delete(Json link) async {
    if (!await confirm(context, tr('删除这个链接？'), message: tr('别人就不能再用它添加这个文件夹了。'), ok: tr('删除'), destructive: true)) return;
    try {
      await _s.send('deleteChatFolderInviteLink', {'chat_folder_id': widget.folderId, 'invite_link': link.s('invite_link')});
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final links = _links;
    return GroupedScaffold(
      title: Text(tr('分享文件夹')),
      body: links == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : ListView(
              children: [
                SettingsGroup(
                  children: [SettingsRow(icon: Icons.add_link, title: tr('创建链接'), onTap: _create)],
                ),
                if (links.isNotEmpty)
                  SettingsGroup(
                    title: tr('已有的链接'),
                    children: [
                      for (final l in links)
                        SettingsRow(
                          icon: Icons.link,
                          title: l.s('invite_link').replaceFirst('https://', ''),
                          subtitle: Text(tr('{n} 个聊天', {'n': l.li('chat_ids').length})),
                          trailing: IconButton(icon: const Icon(Icons.delete_outline), tooltip: tr('删除'), onPressed: () => _delete(l)),
                          onTap: () async {
                            await Clipboard.setData(ClipboardData(text: l.s('invite_link')));
                            if (context.mounted) showSnack(context, tr('已复制'));
                          },
                        ),
                    ],
                  ),
              ],
            ),
    );
  }
}

/// Opens a t.me/addlist link: what the folder has, and adding it (or the chats
/// it has that this account is not in yet).
Future<void> openFolderInviteLink(BuildContext context, Session s, String link) async {
  final Json info;
  try {
    info = await s.send('checkChatFolderInviteLink', {'invite_link': link});
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
    return;
  }
  if (!context.mounted) return;
  final missing = info.li('missing_chat_ids');
  final added = info.li('added_chat_ids');
  final folder = info.o('chat_folder_info');
  final name = folder?.o('name')?.o('text')?.s('text') ?? '';
  final existing = (folder?.i('id') ?? 0) != 0;
  if (missing.isEmpty) {
    showSnack(context, existing ? tr('你已经有这个文件夹了') : tr('这个文件夹里的聊天你都已经加入了'));
    return;
  }
  final chosen = {...missing};
  final ok = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setSheet) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.folder_shared_outlined, size: 44),
              const SizedBox(height: 6),
              Text(existing ? tr('给「{name}」添加聊天', {'name': name}) : tr('添加文件夹「{name}」', {'name': name}), style: Theme.of(context).textTheme.titleMedium),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  tr('会加入下面勾选的 {n} 个群组和频道。', {'n': chosen.length}),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final id in missing)
                      CheckboxListTile(
                        value: chosen.contains(id),
                        onChanged: (on) => setSheet(() => on == true ? chosen.add(id) : chosen.remove(id)),
                        secondary: ChatAvatar(session: s, chatId: id, size: 36),
                        title: Text(s.chats[id]?.s('title') ?? '…'),
                      ),
                    for (final id in added)
                      ListTile(
                        leading: ChatAvatar(session: s, chatId: id, size: 36),
                        title: Text(s.chats[id]?.s('title') ?? '…'),
                        trailing: Text(tr('已加入'), style: Theme.of(context).textTheme.bodySmall),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: chosen.isEmpty ? null : () => Navigator.pop(context, true),
                  child: Text(existing ? tr('加入这些聊天') : tr('添加文件夹')),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  try {
    await s.send('addChatFolderByInviteLink', {'invite_link': link, 'chat_ids': chosen.toList()});
    if (context.mounted) showSnack(context, existing ? tr('已加入') : tr('已添加文件夹「{name}」', {'name': name}));
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
  }
}
