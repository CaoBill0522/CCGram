// Chat folders: the list of them (in the order of the tabs, which can be
// changed), the ones Telegram suggests, and making or changing one.
import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/stores.dart';
import '../../td/td_json.dart';
import 'folder_links.dart';
import '../widgets/design.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';
import '../widgets/glass.dart';

String folderName(Json folder) => folder.o('name')?.o('text')?.s('text') ?? '';

/// The folders, as the tabs over the chat list show them.
class ChatFoldersPage extends StatefulWidget {
  const ChatFoldersPage({super.key, required this.session});

  final Session session;

  @override
  State<ChatFoldersPage> createState() => _ChatFoldersPageState();
}

class _ChatFoldersPageState extends State<ChatFoldersPage> {
  List<Json> _suggested = const [];

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _loadSuggested();
  }

  Future<void> _loadSuggested() async {
    try {
      final r = await _s.send('getRecommendedChatFolders');
      if (mounted) setState(() => _suggested = r.l('chat_folders'));
    } catch (_) {}
  }

  /// The tabs in order, "全部" (the main list) among them as 0.
  List<int> get _order {
    final ids = [for (final f in _s.chats.folders) f.i('id')];
    return ids..insert(_s.chats.mainListPosition.clamp(0, ids.length), 0);
  }

  Future<void> _move(int from, int to) async {
    final order = _order;
    order.insert(to, order.removeAt(from));
    final main = order.indexOf(0);
    try {
      await _s.send('reorderChatFolders', {'chat_folder_ids': order.where((id) => id != 0).toList(), 'main_chat_list_position': main});
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _add(Json suggestion) async {
    try {
      await _s.send('createChatFolder', {'folder': suggestion.o('folder')});
      if (!mounted) return;
      showSnack(context, tr('已添加文件夹「{name}」', {'name': folderName(suggestion.o('folder')!)}));
      _loadSuggested();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  void _edit(int? id) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => FolderEditPage(session: _s, folderId: id),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GroupedScaffold(
      title: Text(tr('聊天文件夹')),
      body: ListenableBuilder(
        listenable: _s.chats.foldersPulse,
        builder: (context, _) {
          final byId = {for (final f in _s.chats.folders) f.i('id'): f};
          final order = _order;
          return ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              SettingsGroup(
                children: [SettingsRow(icon: Icons.create_new_folder_outlined, title: tr('新建文件夹'), onTap: () => _edit(null))],
              ),
              if (byId.isNotEmpty)
                SettingsGroup(
                  title: tr('我的文件夹'),
                  children: [
                    ReorderableListView(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      buildDefaultDragHandles: false,
                      onReorderItem: _move,
                      children: [
                        for (final (i, id) in order.indexed)
                          Material(
                            key: ValueKey(('folder', id)),
                            color: groupedCard(scheme),
                            child: SettingsRow(
                              icon: id == 0 ? Icons.chat_bubble_outline : Icons.folder_outlined,
                              iconColor: id == 0 ? TileColors.gray : TileColors.blue,
                              title: id == 0 ? tr('全部') : folderName(byId[id]!),
                              subtitle: id == 0 ? Text(tr('所有聊天')) : null,
                              onTap: id == 0 ? null : () => _edit(id),
                              trailing: ReorderableDragStartListener(
                                index: i,
                                child: Icon(Icons.drag_handle, color: scheme.outline),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              if (_suggested.isNotEmpty)
                SettingsGroup(
                  title: tr('推荐的文件夹'),
                  children: [
                    for (final r in _suggested)
                      SettingsRow(
                        icon: Icons.folder_special_outlined,
                        iconColor: TileColors.orange,
                        title: folderName(r.o('folder') ?? const {}),
                        subtitle: Text(r.s('description')),
                        trailing: FilledButton.tonal(
                          style: const ButtonStyle(
                            minimumSize: WidgetStatePropertyAll(Size(0, 36)),
                            padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14)),
                          ),
                          onPressed: () => _add(r),
                          child: Text(tr('添加')),
                        ),
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Making a folder, or changing one ([folderId]): its name, the kinds of chat
/// and the chats it takes in, and what it leaves out.
class FolderEditPage extends StatefulWidget {
  const FolderEditPage({super.key, required this.session, this.folderId});

  final Session session;
  final int? folderId;

  @override
  State<FolderEditPage> createState() => _FolderEditPageState();
}

class _FolderEditPageState extends State<FolderEditPage> {
  final _name = TextEditingController();

  /// TDLib's `chatFolder` as it was, kept for what this page does not change.
  Json _folder = const {};
  bool _loading = true;
  bool _saving = false;

  final _flags = <String, bool>{
    'include_contacts': false,
    'include_non_contacts': false,
    'include_groups': false,
    'include_channels': false,
    'include_bots': false,
    'exclude_muted': false,
    'exclude_read': false,
    'exclude_archived': false,
  };
  List<int> _included = [];
  List<int> _excluded = [];

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
    final id = widget.folderId;
    if (id == null) {
      _loading = false;
      return;
    }
    _s
        .send('getChatFolder', {'chat_folder_id': id})
        .then(
          (f) {
            if (!mounted) return;
            setState(() {
              _folder = f;
              _name.text = folderName(f);
              for (final k in _flags.keys) {
                _flags[k] = f.b(k);
              }
              _included = [...f.li('pinned_chat_ids'), ...f.li('included_chat_ids')];
              _excluded = f.li('excluded_chat_ids');
              _loading = false;
            });
          },
          onError: (Object e) {
            if (!mounted) return;
            showSnack(context, describeError(e));
            Navigator.pop(context);
          },
        );
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get _ready =>
      _name.text.trim().isNotEmpty &&
      (_included.isNotEmpty || ['include_contacts', 'include_non_contacts', 'include_groups', 'include_channels', 'include_bots'].any((k) => _flags[k]!));

  Future<void> _save() async {
    setState(() => _saving = true);
    final pinned = _folder.li('pinned_chat_ids').where(_included.contains).toList();
    final folder = {
      '@type': 'chatFolder',
      'name': {
        '@type': 'chatFolderName',
        'text': {'@type': 'formattedText', 'text': _name.text.trim(), 'entities': const <dynamic>[]},
        'animate_custom_emoji': false,
      },
      'icon': _folder['icon'],
      'color_id': _folder['color_id'] ?? -1,
      'is_shareable': _folder.b('is_shareable'),
      'pinned_chat_ids': pinned,
      'included_chat_ids': _included.where((id) => !pinned.contains(id)).toList(),
      'excluded_chat_ids': _excluded,
      ..._flags,
    };
    try {
      if (widget.folderId == null) {
        await _s.send('createChatFolder', {'folder': folder});
      } else {
        await _s.send('editChatFolder', {'chat_folder_id': widget.folderId, 'folder': folder});
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showSnack(context, describeError(e));
    }
  }

  Future<void> _delete() async {
    if (!await confirm(context, tr('删除文件夹「{name}」？', {'name': folderName(_folder)}), message: tr('里面的聊天不会被删除。'), ok: tr('删除'), destructive: true)) return;
    try {
      await _s.send('deleteChatFolder', {'chat_folder_id': widget.folderId, 'leave_chat_ids': const <int>[]});
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _pick({required bool include}) async {
    final chosen = await Navigator.push<List<int>>(
      context,
      MaterialPageRoute(
        builder: (_) => ChatsPickerPage(session: _s, title: include ? tr('包含的聊天') : tr('排除的聊天'), selected: include ? _included : _excluded),
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      if (include) {
        _included = chosen;
        _excluded = _excluded.where((id) => !chosen.contains(id)).toList();
      } else {
        _excluded = chosen;
        _included = _included.where((id) => !chosen.contains(id)).toList();
      }
    });
  }

  Widget _chatRow(int id, VoidCallback onRemove) {
    final chat = _s.chats[id];
    return SettingsRow(
      leading: ChatAvatar(session: _s, chatId: id, size: 30),
      title: chat == null ? tr('聊天') : chatTitle(_s, chat),
      trailing: IconButton(
        icon: Icon(Icons.remove_circle_outline, color: Theme.of(context).colorScheme.error),
        tooltip: tr('移除'),
        onPressed: onRemove,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget flag(String key, IconData icon, Color color, String title) => SettingsRow(
      icon: icon,
      iconColor: color,
      title: title,
      trailing: Switch.adaptive(value: _flags[key]!, onChanged: (v) => setState(() => _flags[key] = v)),
      onTap: () => setState(() => _flags[key] = !_flags[key]!),
    );
    return GroupedScaffold(
      title: Text(widget.folderId == null ? tr('新建文件夹') : tr('编辑文件夹')),
      actions: [TextButton(onPressed: _ready && !_saving && !_loading ? _save : null, child: Text(tr('完成')))],
      body: _loading
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                SettingsGroup(
                  title: tr('名称'),
                  children: [
                    GroupedContent(
                      child: TextField(
                        controller: _name,
                        maxLength: 12,
                        autofocus: widget.folderId == null,
                        decoration: InputDecoration(hintText: tr('文件夹名称'), border: InputBorder.none, filled: false, isDense: true, counterText: ''),
                      ),
                    ),
                  ],
                ),
                SettingsGroup(
                  title: tr('包含'),
                  children: [
                    flag('include_contacts', Icons.person_outline, TileColors.blue, tr('联系人')),
                    flag('include_non_contacts', Icons.person_off_outlined, TileColors.teal, tr('非联系人')),
                    flag('include_groups', Icons.group_outlined, TileColors.green, tr('群组')),
                    flag('include_channels', Icons.campaign_outlined, TileColors.orange, tr('频道')),
                    flag('include_bots', Icons.smart_toy_outlined, TileColors.purple, tr('机器人')),
                    SettingsRow(icon: Icons.add, title: tr('添加聊天'), onTap: () => _pick(include: true)),
                    for (final id in _included) _chatRow(id, () => setState(() => _included.remove(id))),
                  ],
                ),
                SettingsGroup(
                  title: tr('排除'),
                  children: [
                    flag('exclude_muted', Icons.notifications_off_outlined, TileColors.gray, tr('已静音的')),
                    flag('exclude_read', Icons.mark_chat_read_outlined, TileColors.gray, tr('已读的')),
                    flag('exclude_archived', Icons.archive_outlined, TileColors.gray, tr('已归档的')),
                    SettingsRow(icon: Icons.add, iconColor: TileColors.red, title: tr('排除聊天'), onTap: () => _pick(include: false)),
                    for (final id in _excluded) _chatRow(id, () => setState(() => _excluded.remove(id))),
                  ],
                ),
                if (widget.folderId != null)
                  SettingsGroup(
                    children: [
                      SettingsRow(
                        icon: Icons.ios_share,
                        title: tr('分享文件夹'),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => FolderLinksPage(session: _s, folderId: widget.folderId!),
                          ),
                        ),
                      ),
                    ],
                  ),
                if (widget.folderId != null)
                  SettingsGroup(
                    children: [SettingsRow(title: tr('删除文件夹'), destructive: true, centered: true, onTap: _delete)],
                  ),
              ],
            ),
    );
  }
}

/// Several chats ticked from the chat list. Returns the ones ticked.
class ChatsPickerPage extends StatefulWidget {
  const ChatsPickerPage({super.key, required this.session, required this.title, this.selected = const []});

  final Session session;
  final String title;
  final List<int> selected;

  @override
  State<ChatsPickerPage> createState() => _ChatsPickerPageState();
}

class _ChatsPickerPageState extends State<ChatsPickerPage> {
  late final List<int> _chosen = [...widget.selected];
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    const key = ChatListKey.main();
    return Scaffold(
      appBar: FloatingAppBar(
        title: Text(widget.title),
        actions: [TextButton(onPressed: () => Navigator.pop(context, _chosen), child: Text(tr('完成')))],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.page, 4, Space.page, 8),
            child: TextField(
              decoration: InputDecoration(hintText: tr('搜索'), prefixIcon: const Icon(Icons.search), isDense: true),
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
            ),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: s.chats.listListenable(key),
              builder: (context, _) {
                final ids = s.chats.ordered(key).where((id) {
                  final c = s.chats[id];
                  return c != null && (_query.isEmpty || chatTitle(s, c).toLowerCase().contains(_query));
                }).toList();
                return ListView.builder(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount: ids.length,
                  itemBuilder: (context, i) => CheckboxListTile(
                    secondary: ChatAvatar(session: s, chatId: ids[i], size: 40),
                    title: Text(chatTitle(s, s.chats[ids[i]]!), maxLines: 1, overflow: TextOverflow.ellipsis),
                    value: _chosen.contains(ids[i]),
                    onChanged: (v) => setState(() => v == true ? _chosen.add(ids[i]) : _chosen.remove(ids[i])),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
