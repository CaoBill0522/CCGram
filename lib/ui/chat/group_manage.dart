import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';

import '../../app.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../home/chat_list.dart';
import '../settings/account_page.dart' show AvatarCropPage;
import '../widgets/td_widgets.dart';
import '../widgets/design.dart';
import 'admin_pages.dart';
import '../../l10n/l10n.dart';
import '../widgets/glass.dart';

/// What the signed-in account may do in a group or channel.
class ChatRights {
  const ChatRights({
    this.isCreator = false,
    this.isAdmin = false,
    this.canChangeInfo = false,
    this.canInvite = false,
    this.canRestrict = false,
    this.canPromote = false,
    this.canManageVideoChats = false,
  });

  final bool isCreator;
  final bool isAdmin;
  final bool canChangeInfo;
  final bool canInvite;
  final bool canRestrict;
  final bool canPromote;

  /// Start voice chats and run them (mute others, end them).
  final bool canManageVideoChats;

  static ChatRights of(Session s, Json chat) {
    final type = chat.o('type');
    final Json? status = switch (type?.type) {
      'chatTypeBasicGroup' => s.users.basicGroups[type!.i('basic_group_id')]?.o('status'),
      'chatTypeSupergroup' => s.users.supergroups[type!.i('supergroup_id')]?.o('status'),
      _ => null,
    };
    switch (status?.type) {
      case 'chatMemberStatusCreator':
        return const ChatRights(
          isCreator: true,
          isAdmin: true,
          canChangeInfo: true,
          canInvite: true,
          canRestrict: true,
          canPromote: true,
          canManageVideoChats: true,
        );
      case 'chatMemberStatusAdministrator':
        final r = status!.o('rights') ?? const <String, dynamic>{};
        return ChatRights(
          isAdmin: true,
          canChangeInfo: r.b('can_change_info'),
          canInvite: r.b('can_invite_users'),
          canRestrict: r.b('can_restrict_members'),
          canPromote: r.b('can_promote_members'),
          canManageVideoChats: r.b('can_manage_video_chats'),
        );
      case 'chatMemberStatusMember':
        // In channels ordinary subscribers can do nothing; in groups it depends on the
        // group's member permissions.
        if (isChannelChat(chat)) return const ChatRights();
        final p = chat.o('permissions') ?? const <String, dynamic>{};
        return ChatRights(canChangeInfo: p.b('can_change_info'), canInvite: p.b('can_invite_users'));
      default:
        return const ChatRights();
    }
  }
}

String _kind(Json chat) => isChannelChat(chat) ? tr('频道') : tr('群组');

/// Adds users to a chat and reports those Telegram refused (privacy settings).
Future<void> addMembers(BuildContext context, Session s, Json chat, List<int> userIds) async {
  if (userIds.isEmpty) return;
  final chatId = chat.i('id');
  var failed = 0;
  try {
    if (chat.o('type')?.type == 'chatTypeBasicGroup') {
      // Basic groups take one member per request.
      for (final id in userIds) {
        try {
          final r = await s.send('addChatMember', {'chat_id': chatId, 'user_id': id, 'forward_limit': 100});
          failed += r.l('failed_to_add_members').length;
        } catch (_) {
          failed++;
        }
      }
    } else {
      final r = await s.send('addChatMembers', {'chat_id': chatId, 'user_ids': userIds});
      failed = r.l('failed_to_add_members').length;
    }
    if (!context.mounted) return;
    final added = userIds.length - failed;
    showSnack(
      context,
      failed == 0 ? tr('已添加 {added} 位成员', {'added': added}) : tr('已添加 {added} 位，{failed} 位因对方的隐私设置无法添加，可以把邀请链接发给他们', {'added': added, 'failed': failed}),
    );
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
  }
}

// ---------------------------------------------------------------------------

/// Pick several users from the contact list (or look one up by username).
/// Pops with the chosen user ids.
class UserPickerPage extends StatefulWidget {
  const UserPickerPage({super.key, required this.session, required this.title, this.exclude = const {}, this.confirmLabel});

  final Session session;
  final String title;
  final Set<int> exclude;

  /// 完成 when not given.
  final String? confirmLabel;

  @override
  State<UserPickerPage> createState() => _UserPickerPageState();
}

class _UserPickerPageState extends State<UserPickerPage> {
  List<int> _contacts = [];
  final List<int> _selected = [];
  bool _loading = true;
  String _query = '';
  int? _byUsername;
  int _lookup = 0;

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await _s.send('getContacts');
      final ids = r.li('user_ids').where((id) => !widget.exclude.contains(id) && id != _s.users.myId).toList()
        ..sort((a, b) => userDisplayName(_s.users.users[a]).toLowerCase().compareTo(userDisplayName(_s.users.users[b]).toLowerCase()));
      if (mounted) setState(() => _contacts = ids);
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _onQuery(String value) async {
    final q = value.trim();
    final gen = ++_lookup;
    setState(() {
      _query = q;
      _byUsername = null;
    });
    final name = q.startsWith('@') ? q.substring(1) : q;
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]{4,31}$').hasMatch(name)) return;
    try {
      final chat = await _s.send('searchPublicChat', {'username': name});
      if (gen != _lookup || !mounted) return;
      final userId = privateUserId(chat);
      final user = _s.users.users[userId];
      if (userId != 0 && user?.o('type')?.type == 'userTypeRegular' && !widget.exclude.contains(userId) && userId != _s.users.myId) {
        setState(() => _byUsername = userId);
      }
    } catch (_) {
      // No such username.
    }
  }

  void _toggle(int id) => setState(() => _selected.contains(id) ? _selected.remove(id) : _selected.add(id));

  Widget _tile(int id, {String? note}) {
    final u = _s.users.users[id];
    final selected = _selected.contains(id);
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: UserAvatar(session: _s, userId: id, size: 40),
      title: Text(userDisplayName(u), maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(note ?? userStatusText(u), maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Icon(selected ? Icons.check_circle : Icons.radio_button_unchecked, color: selected ? scheme.primary : scheme.outline),
      onTap: () => _toggle(id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.toLowerCase().replaceFirst('@', '');
    final shown = q.isEmpty
        ? _contacts
        : _contacts.where((id) {
            final u = _s.users.users[id];
            return userDisplayName(u).toLowerCase().contains(q) || (usernameOf(u) ?? '').toLowerCase().contains(q);
          }).toList();
    final extra = _byUsername != null && !shown.contains(_byUsername) ? _byUsername : null;
    return Scaffold(
      appBar: FloatingAppBar(
        title: Text(_selected.isEmpty ? widget.title : tr('已选择 {n} 人', {'n': _selected.length})),
        actions: [
          TextButton(onPressed: _selected.isEmpty ? null : () => Navigator.pop(context, List<int>.of(_selected)), child: Text(widget.confirmLabel ?? tr('完成'))),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.page, 4, Space.page, 8),
            child: TextField(
              autocorrect: false,
              decoration: InputDecoration(hintText: tr('搜索联系人，或输入 @用户名'), prefixIcon: Icon(Icons.search), isDense: true),
              onChanged: _onQuery,
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
                : shown.isEmpty && extra == null
                ? CenteredMessage(icon: Icons.people_outline, title: tr('没有可选的联系人'))
                : ListView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      if (extra != null) _tile(extra, note: tr('@{usernameOf} · 通过用户名找到', {'usernameOf': usernameOf(_s.users.users[extra]) ?? ''})),
                      for (final id in shown) _tile(id),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------

/// Create a group or a channel.
class NewChatPage extends StatefulWidget {
  const NewChatPage({super.key, required this.session, required this.channel});

  final Session session;
  final bool channel;

  @override
  State<NewChatPage> createState() => _NewChatPageState();
}

class _NewChatPageState extends State<NewChatPage> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  List<int> _members = [];
  bool _busy = false;
  String? _error;

  Session get _s => widget.session;

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final ids = await Navigator.push<List<int>>(
      context,
      MaterialPageRoute(
        builder: (_) => UserPickerPage(session: _s, title: widget.channel ? tr('邀请订阅者') : tr('添加成员'), exclude: _members.toSet()),
      ),
    );
    if (ids != null && mounted) setState(() => _members = [..._members, ...ids]);
  }

  Future<void> _create() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = tr('请填写名称'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final int chatId;
      var failed = 0;
      if (widget.channel) {
        final chat = await _s.send('createNewSupergroupChat', {
          'title': title,
          'is_forum': false,
          'is_channel': true,
          'description': _description.text.trim(),
          'message_auto_delete_time': 0,
          'for_import': false,
        });
        chatId = chat.i('id');
        if (_members.isNotEmpty) {
          try {
            final r = await _s.send('addChatMembers', {'chat_id': chatId, 'user_ids': _members});
            failed = r.l('failed_to_add_members').length;
          } catch (_) {
            failed = _members.length;
          }
        }
      } else {
        final r = await _s.send('createNewBasicGroupChat', {'user_ids': _members, 'title': title, 'message_auto_delete_time': 0});
        chatId = r.i('chat_id');
        failed = r.o('failed_to_add_members')?.l('failed_to_add_members').length ?? 0;
        final description = _description.text.trim();
        if (description.isNotEmpty) _s.post('setChatDescription', {'chat_id': chatId, 'description': description});
      }
      if (!mounted) return;
      if (failed > 0) showSnack(context, tr('{failed} 位成员因隐私设置无法直接添加，可以把邀请链接发给他们', {'failed': failed}));
      // Replace this page (and the "new chat" page under it) with the new chat.
      Navigator.popUntil(context, (r) => r.isFirst);
      openChat(context, _s, chatId);
    } catch (e) {
      if (mounted) setState(() => _error = describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final what = widget.channel ? tr('频道') : tr('群组');
    return Scaffold(
      appBar: FloatingAppBar(
        title: Text(tr('新建{what}', {'what': what})),
        actions: [
          TextButton(
            onPressed: _busy ? null : _create,
            child: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('创建')),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _title,
            autofocus: true,
            maxLength: 128,
            decoration: InputDecoration(labelText: tr('{what}名称', {'what': what}), counterText: ''),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _description,
            maxLength: 255,
            minLines: 2,
            maxLines: 4,
            decoration: InputDecoration(labelText: tr('简介（可选）')),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: TextStyle(color: scheme.error)),
            ),
          const SizedBox(height: 16),
          Row(
            children: [
              Text(
                widget.channel ? tr('邀请订阅者（{n}）', {'n': _members.length}) : tr('成员（{n}）', {'n': _members.length}),
                style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600, fontSize: 13),
              ),
              const Spacer(),
              TextButton.icon(onPressed: _pick, icon: const Icon(Icons.person_add_alt, size: 18), label: Text(tr('添加'))),
            ],
          ),
          for (final id in _members)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: UserAvatar(session: _s, userId: id, size: 40),
              title: Text(userDisplayName(_s.users.users[id])),
              trailing: IconButton(icon: const Icon(Icons.close, size: 20), onPressed: () => setState(() => _members.remove(id))),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------

/// Edit a group or channel: photo, name, description, invite link, permissions.
class EditChatPage extends StatefulWidget {
  const EditChatPage({super.key, required this.session, required this.chatId, required this.description});

  final Session session;
  final int chatId;
  final String description;

  @override
  State<EditChatPage> createState() => _EditChatPageState();
}

class _EditChatPageState extends State<EditChatPage> {
  late final _title = TextEditingController(text: widget.session.chats[widget.chatId]?.s('title') ?? '');
  late final _description = TextEditingController(text: widget.description);
  bool _saving = false;
  bool _photoBusy = false;
  String? _link;
  bool _linkBusy = false;

  Session get _s => widget.session;
  Json get _chat => _s.chats[widget.chatId] ?? const {};

  @override
  void initState() {
    super.initState();
    _loadLink();
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<Json?> _fullInfo() {
    final type = _chat.o('type');
    return type?.type == 'chatTypeSupergroup'
        ? _s.users.loadSupergroupFull(type!.i('supergroup_id'))
        : _s.users.loadBasicGroupFull(type?.i('basic_group_id') ?? 0);
  }

  Future<void> _loadLink() async {
    final rights = ChatRights.of(_s, _chat);
    if (!rights.isAdmin || !rights.canInvite) return;
    final full = await _fullInfo();
    final link = full?.o('invite_link')?.s('invite_link') ?? '';
    if (mounted) setState(() => _link = link);
  }

  Future<void> _newLink({required bool replace}) async {
    if (replace && !await confirm(context, tr('重置邀请链接？'), message: tr('旧链接会立即失效，已经通过它加入的成员不受影响。'), ok: tr('重置'), destructive: true)) return;
    setState(() => _linkBusy = true);
    try {
      final r = await _s.send('replacePrimaryChatInviteLink', {'chat_id': widget.chatId});
      if (mounted) setState(() => _link = r.s('invite_link'));
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    } finally {
      if (mounted) setState(() => _linkBusy = false);
    }
  }

  Future<void> _changePhoto() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(leading: const Icon(Icons.photo_library_outlined), title: Text(tr('从相册选择')), onTap: () => Navigator.pop(context, ImageSource.gallery)),
            ListTile(leading: const Icon(Icons.photo_camera_outlined), title: Text(tr('拍照')), onTap: () => Navigator.pop(context, ImageSource.camera)),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    try {
      final picked = await ImagePicker().pickImage(source: source, maxWidth: 2048, maxHeight: 2048);
      if (picked == null || !mounted) return;
      final cropped = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => AvatarCropPage(path: picked.path)));
      if (cropped == null || !mounted) return;
      setState(() => _photoBusy = true);
      await _s.send('setChatPhoto', {
        'chat_id': widget.chatId,
        'photo': {
          '@type': 'inputChatPhotoStatic',
          'photo': {'@type': 'inputFileLocal', 'path': cropped},
        },
      });
      if (mounted) showSnack(context, tr('头像已更新'));
    } catch (e) {
      if (mounted) showSnack(context, e is TdError ? describeError(e) : tr('操作失败：{e}', {'e': e}));
    } finally {
      if (mounted) setState(() => _photoBusy = false);
    }
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    final description = _description.text.trim();
    if (title.isEmpty) {
      showSnack(context, tr('名称不能为空'));
      return;
    }
    setState(() => _saving = true);
    try {
      if (title != _chat.s('title')) await _s.send('setChatTitle', {'chat_id': widget.chatId, 'title': title});
      if (description != widget.description) await _s.send('setChatDescription', {'chat_id': widget.chatId, 'description': description});
      await _fullInfo();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _leaveOrDelete({required bool delete}) async {
    final what = _kind(_chat);
    final ok = delete
        ? await confirm(
            context,
            tr('解散这个{what}？', {'what': what}),
            message: tr('「{title}」和里面的全部消息会对所有成员永久删除，无法恢复。', {'title': _chat.s('title')}),
            ok: tr('永久删除'),
            destructive: true,
          )
        : await confirm(context, tr('退出「{title}」？', {'title': _chat.s('title')}), ok: tr('退出'), destructive: true);
    if (!ok || !mounted) return;
    try {
      _s.addon?.onRemoving(widget.chatId);
      dustChatOnRemoval(widget.chatId);
      if (delete) {
        await _s.send('deleteChat', {'chat_id': widget.chatId});
      } else {
        await _s.send('leaveChat', {'chat_id': widget.chatId});
        _s.post('deleteChatHistory', {'chat_id': widget.chatId, 'remove_from_chat_list': true, 'revoke': false});
      }
      App.popToRoot();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chat = _chat;
    final what = _kind(chat);
    final rights = ChatRights.of(_s, chat);
    final link = _link;
    Widget header(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(0, 20, 0, 6),
      child: Text(
        text,
        style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600, fontSize: 13),
      ),
    );
    return Scaffold(
      appBar: FloatingAppBar(
        title: Text(tr('编辑{what}', {'what': what})),
        actions: [
          if (rights.canChangeInfo)
            TextButton(
              onPressed: _saving ? null : _save,
              child: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('保存')),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          if (rights.canChangeInfo) ...[
            Center(
              child: GestureDetector(
                onTap: _photoBusy ? null : _changePhoto,
                child: Stack(
                  children: [
                    ChatAvatar(session: _s, chatId: widget.chatId, size: 92),
                    if (_photoBusy)
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: Colors.black45, borderRadius: AvatarStyle.of(context).radius(92)),
                          child: const Center(
                            child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Center(
              child: TextButton(onPressed: _photoBusy ? null : _changePhoto, child: Text(tr('更换头像'))),
            ),
            TextField(
              controller: _title,
              maxLength: 128,
              decoration: InputDecoration(labelText: tr('{what}名称', {'what': what}), counterText: ''),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _description,
              maxLength: 255,
              minLines: 2,
              maxLines: 5,
              decoration: InputDecoration(labelText: tr('简介')),
            ),
          ],
          if (link != null) ...[
            header(tr('邀请链接')),
            if (link.isEmpty)
              FilledButton.tonal(onPressed: _linkBusy ? null : () => _newLink(replace: false), child: Text(tr('生成邀请链接')))
            else ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(Radii.medium)),
                child: SelectableText(link, style: const TextStyle(fontSize: 15)),
              ),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: link));
                      showSnack(context, tr('链接已复制'));
                    },
                    icon: const Icon(Icons.copy, size: 18),
                    label: Text(tr('复制')),
                  ),
                  Builder(
                    builder: (context) => TextButton.icon(
                      onPressed: () {
                        final box = context.findRenderObject() as RenderBox?;
                        SharePlus.instance.share(ShareParams(text: link, sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size));
                      },
                      icon: const Icon(Icons.ios_share, size: 18),
                      label: Text(tr('分享')),
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _linkBusy ? null : () => _newLink(replace: true),
                    style: TextButton.styleFrom(foregroundColor: scheme.error),
                    child: Text(tr('重置')),
                  ),
                ],
              ),
            ],
          ],
          if (rights.isAdmin) ...[
            header(tr('管理')),
            if (rights.canInvite) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.how_to_reg_outlined),
                title: Text(tr('入群申请')),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if ((chat.o('pending_join_requests')?.i('total_count') ?? 0) > 0)
                      CountBadge(color: scheme.primary, foreground: scheme.onPrimary, child: Text('${chat.o('pending_join_requests')!.i('total_count')}')),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => JoinRequestsPage(session: _s, chatId: widget.chatId),
                  ),
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.link),
                title: Text(tr('管理邀请链接')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => InviteLinksPage(session: _s, chatId: widget.chatId),
                  ),
                ),
              ),
            ],
            // Basic groups keep no log.
            if (chat.o('type')?.type == 'chatTypeSupergroup')
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history),
                title: Text(tr('操作日志')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AdminLogPage(session: _s, chatId: widget.chatId),
                  ),
                ),
              ),
          ],
          if (rights.canRestrict && !isChannelChat(chat)) ...[
            header(tr('权限')),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.rule),
              title: Text(tr('成员权限')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => PermissionsPage(session: _s, chatId: widget.chatId),
                ),
              ),
            ),
          ],
          header(tr('其他')),
          if (rights.isCreator)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.delete_forever_outlined, color: scheme.error),
              title: Text(tr('解散{what}', {'what': what}), style: TextStyle(color: scheme.error)),
              onTap: () => _leaveOrDelete(delete: true),
            )
          else
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.logout, color: scheme.error),
              title: Text(tr('退出{what}', {'what': what}), style: TextStyle(color: scheme.error)),
              onTap: () => _leaveOrDelete(delete: false),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------

/// What ordinary members of a group are allowed to do.
class PermissionsPage extends StatefulWidget {
  const PermissionsPage({super.key, required this.session, required this.chatId});

  final Session session;
  final int chatId;

  @override
  State<PermissionsPage> createState() => _PermissionsPageState();
}

class _PermissionsPageState extends State<PermissionsPage> {
  static Map<String, String> get _labels => {
    'can_send_basic_messages': tr('发送文字消息'),
    'can_send_photos': tr('发送图片'),
    'can_send_videos': tr('发送视频'),
    'can_send_documents': tr('发送文件'),
    'can_send_audios': tr('发送音乐'),
    'can_send_voice_notes': tr('发送语音'),
    'can_send_video_notes': tr('发送视频留言'),
    'can_send_other_messages': tr('发送贴纸和 GIF'),
    'can_send_polls': tr('发起投票'),
    'can_add_link_previews': tr('显示链接预览'),
    'can_react_to_messages': tr('表情回应'),
    'can_invite_users': tr('邀请新成员'),
    'can_pin_messages': tr('置顶消息'),
    'can_change_info': tr('修改群名称、头像和简介'),
  };

  late final Json _permissions = Map<String, dynamic>.from(widget.session.chats[widget.chatId]?.o('permissions') ?? const <String, dynamic>{});
  bool _saving = false;
  bool _changed = false;

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      // Everything except plain text depends on being allowed to write at all.
      await widget.session.send('setChatPermissions', {
        'chat_id': widget.chatId,
        'permissions': {..._permissions, '@type': 'chatPermissions'},
      });
      if (!mounted) return;
      showSnack(context, tr('权限已更新'));
      Navigator.pop(context);
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: FloatingAppBar(
        title: Text(tr('成员权限')),
        actions: [
          TextButton(
            onPressed: _saving || !_changed ? null : _save,
            child: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('保存')),
          ),
        ],
      ),
      body: ListView(
        children: [
          for (final e in _labels.entries)
            SwitchListTile(
              title: Text(e.value),
              value: _permissions.b(e.key),
              onChanged: (v) => setState(() {
                _permissions[e.key] = v;
                _changed = true;
              }),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------

/// Administrator rights granted when someone is promoted from this app.
Json defaultAdminRights({required bool channel}) => {
  '@type': 'chatAdministratorRights',
  'can_manage_chat': true,
  'can_change_info': true,
  'can_post_messages': channel,
  'can_edit_messages': channel,
  'can_delete_messages': true,
  'can_invite_users': true,
  'can_restrict_members': true,
  'can_pin_messages': !channel,
  'can_manage_topics': false,
  'can_promote_members': false,
  'can_manage_video_chats': true,
  'can_post_stories': false,
  'can_edit_stories': false,
  'can_delete_stories': false,
  'is_anonymous': false,
};

/// Actions on one member of a group or channel. Returns true if something changed.
Future<bool> showMemberActions(BuildContext context, Session s, Json chat, Json member, {required VoidCallback onOpenProfile}) async {
  final rights = ChatRights.of(s, chat);
  final sender = member.o('member_id');
  final status = member.o('status');
  final isUser = sender?.type == 'messageSenderUser';
  final isMe = isUser && sender!.i('user_id') == s.users.myId;
  final targetCreator = status?.type == 'chatMemberStatusCreator';
  final targetAdmin = status?.type == 'chatMemberStatusAdministrator';
  // Another admin can only be changed by whoever promoted them (or the owner).
  final editable = !isMe && !targetCreator && (!targetAdmin || rights.isCreator || (status?.b('can_be_edited') ?? false));
  final canPromote = editable && isUser && rights.canPromote;
  final canRemove = editable && rights.canRestrict;
  if (!canPromote && !canRemove) {
    onOpenProfile();
    return false;
  }
  final name = senderName(s, sender);
  final channel = isChannelChat(chat);
  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) {
      final error = Theme.of(context).colorScheme.error;
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: SenderAvatar(session: s, sender: sender, size: 40),
              title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(targetAdmin ? tr('管理员') : (channel ? tr('订阅者') : tr('成员'))),
            ),
            const Divider(),
            ListTile(leading: const Icon(Icons.person_outline), title: Text(tr('查看资料')), onTap: () => Navigator.pop(context, 'profile')),
            if (canPromote)
              ListTile(
                leading: Icon(targetAdmin ? Icons.remove_moderator_outlined : Icons.add_moderator_outlined),
                title: Text(targetAdmin ? tr('取消管理员') : tr('设为管理员')),
                onTap: () => Navigator.pop(context, targetAdmin ? 'demote' : 'promote'),
              ),
            if (canRemove)
              ListTile(
                leading: Icon(Icons.person_remove_outlined, color: error),
                title: Text(channel ? tr('移出频道') : tr('移出群组'), style: TextStyle(color: error)),
                onTap: () => Navigator.pop(context, 'remove'),
              ),
          ],
        ),
      );
    },
  );
  if (action == null || !context.mounted) return false;
  final chatId = chat.i('id');
  try {
    switch (action) {
      case 'profile':
        onOpenProfile();
        return false;
      case 'promote':
        if (!await confirm(
          context,
          tr('把 {name} 设为管理员？', {'name': name}),
          message: channel ? tr('对方将可以发布和编辑内容、删除消息、邀请和移除订阅者、修改频道资料。') : tr('对方将可以删除消息、邀请和移除成员、置顶消息、修改群资料。'),
          ok: tr('设为管理员'),
        )) {
          return false;
        }
        await s.send('setChatMemberStatus', {
          'chat_id': chatId,
          'member_id': sender,
          'status': {'@type': 'chatMemberStatusAdministrator', 'rights': defaultAdminRights(channel: channel)},
        });
        if (context.mounted) showSnack(context, tr('{name} 已成为管理员', {'name': name}));
      case 'demote':
        await s.send('setChatMemberStatus', {
          'chat_id': chatId,
          'member_id': sender,
          'status': {'@type': 'chatMemberStatusMember', 'member_until_date': 0},
        });
        if (context.mounted) showSnack(context, tr('已取消 {name} 的管理员身份', {'name': name}));
      case 'remove':
        final basic = chat.o('type')?.type == 'chatTypeBasicGroup';
        if (!await confirm(
          context,
          tr('把 {name} 移出{v}？', {'name': name, 'v': channel ? tr('频道') : tr('群组')}),
          message: basic ? null : tr('对方会进入「已移除」名单，不能通过链接重新加入，除非管理员再次邀请。'),
          ok: tr('移出'),
          destructive: true,
        )) {
          return false;
        }
        await s.send('setChatMemberStatus', {
          'chat_id': chatId,
          'member_id': sender,
          // Basic groups have no ban list: leaving is all there is.
          'status': basic ? {'@type': 'chatMemberStatusLeft'} : {'@type': 'chatMemberStatusBanned', 'banned_until_date': 0},
        });
        if (context.mounted) showSnack(context, tr('已移出 {name}', {'name': name}));
    }
    return true;
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
    return false;
  }
}
