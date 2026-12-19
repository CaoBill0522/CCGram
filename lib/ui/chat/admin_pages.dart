// For the admins of a group or channel: requests to join, invite links of
// their own (with limits, expiry, approval), and the log of what admins did.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';
import '../widgets/glass.dart';

/// A button sized to its label, for a row (the theme's fill the width).
const _compact = ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 36)), padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14)));

// ---------------------------------------------------------------------------
// Join requests

/// People asking to join, to let in or turn away, one by one or all at once.
class JoinRequestsPage extends StatefulWidget {
  const JoinRequestsPage({super.key, required this.session, required this.chatId});

  final Session session;
  final int chatId;

  @override
  State<JoinRequestsPage> createState() => _JoinRequestsPageState();
}

class _JoinRequestsPageState extends State<JoinRequestsPage> {
  List<Json>? _requests;
  final Set<int> _busy = {};

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await _s.send('getChatJoinRequests', {'chat_id': widget.chatId, 'invite_link': '', 'query': '', 'offset_request': null, 'limit': 100});
      if (mounted) setState(() => _requests = r.l('requests'));
    } catch (e) {
      if (!mounted) return;
      setState(() => _requests = const []);
      showSnack(context, describeError(e));
    }
  }

  Future<void> _answer(int userId, bool approve) async {
    if (!_busy.add(userId)) return;
    setState(() {});
    try {
      await _s.send('processChatJoinRequest', {'chat_id': widget.chatId, 'user_id': userId, 'approve': approve});
      if (!mounted) return;
      setState(() => _requests = [...?_requests?.where((r) => r.i('user_id') != userId)]);
      showSnack(context, approve ? tr('已同意 {name} 加入', {'name': userDisplayName(_s.users.users[userId])}) : tr('已拒绝'));
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    } finally {
      _busy.remove(userId);
      if (mounted) setState(() {});
    }
  }

  Future<void> _answerAll(bool approve) async {
    final n = _requests?.length ?? 0;
    if (!await confirm(
      context,
      approve ? tr('同意全部 {n} 个申请？', {'n': n}) : tr('拒绝全部 {n} 个申请？', {'n': n}),
      ok: approve ? tr('全部同意') : tr('全部拒绝'),
      destructive: !approve,
    )) {
      return;
    }
    try {
      await _s.send('processChatJoinRequests', {'chat_id': widget.chatId, 'invite_link': '', 'approve': approve});
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final requests = _requests;
    final scheme = Theme.of(context).colorScheme;
    return GroupedScaffold(
      title: Text(tr('入群申请')),
      actions: [
        if (requests != null && requests.length > 1)
          PopupMenuButton<bool>(
            onSelected: _answerAll,
            itemBuilder: (context) => [PopupMenuItem(value: true, child: Text(tr('全部同意'))), PopupMenuItem(value: false, child: Text(tr('全部拒绝')))],
          ),
      ],
      body: requests == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : requests.isEmpty
          ? CenteredMessage(icon: Icons.how_to_reg_outlined, title: tr('没有待处理的申请'))
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                SettingsGroup(
                  children: [
                    for (final r in requests)
                      Padding(
                        key: ValueKey(('request', r.i('user_id'))),
                        padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
                        child: Row(
                          children: [
                            UserAvatar(session: _s, userId: r.i('user_id'), size: 40),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(userDisplayName(_s.users.users[r.i('user_id')]), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500)),
                                  if (r.s('bio').isNotEmpty)
                                    Text(
                                      r.s('bio'),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                                    ),
                                  Text(tr('申请于 {time}', {'time': formatFullDate(r.i('date'))}), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            TextButton(
                              style: _compact,
                              onPressed: _busy.contains(r.i('user_id')) ? null : () => _answer(r.i('user_id'), false),
                              child: Text(tr('拒绝')),
                            ),
                            FilledButton.tonal(
                              style: _compact,
                              onPressed: _busy.contains(r.i('user_id')) ? null : () => _answer(r.i('user_id'), true),
                              child: Text(tr('同意')),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// Invite links

/// The invite links the user made for the chat, and those revoked.
class InviteLinksPage extends StatefulWidget {
  const InviteLinksPage({super.key, required this.session, required this.chatId});

  final Session session;
  final int chatId;

  @override
  State<InviteLinksPage> createState() => _InviteLinksPageState();
}

class _InviteLinksPageState extends State<InviteLinksPage> {
  List<Json>? _links;
  List<Json> _revoked = const [];

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<List<Json>> _get(bool revoked) async {
    final r = await _s.send('getChatInviteLinks', {
      'chat_id': widget.chatId,
      'creator_user_id': _s.users.myId,
      'is_revoked': revoked,
      'offset_date': 0,
      'offset_invite_link': '',
      'limit': 100,
    });
    return r.l('invite_links');
  }

  Future<void> _load() async {
    try {
      final links = await _get(false);
      final revoked = await _get(true);
      if (mounted) {
        setState(() {
          _links = links;
          _revoked = revoked;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _links = const []);
      showSnack(context, describeError(e));
    }
  }

  Future<void> _edit([Json? link]) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => InviteLinkEditPage(session: _s, chatId: widget.chatId, link: link),
      ),
    );
    if (changed == true) _load();
  }

  Future<void> _act(Json link) async {
    final revoked = link.b('is_revoked');
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!revoked) ...[
              ListTile(leading: const Icon(Icons.copy), title: Text(tr('复制链接')), onTap: () => Navigator.pop(context, 'copy')),
              ListTile(leading: const Icon(Icons.ios_share), title: Text(tr('分享')), onTap: () => Navigator.pop(context, 'share')),
              if (!link.b('is_primary')) ListTile(leading: const Icon(Icons.edit_outlined), title: Text(tr('编辑')), onTap: () => Navigator.pop(context, 'edit')),
            ],
            ListTile(leading: const Icon(Icons.people_outline), title: Text(tr('通过它加入的人')), onTap: () => Navigator.pop(context, 'members')),
            if (!revoked && !link.b('is_primary'))
              ListTile(
                leading: Icon(Icons.link_off, color: Theme.of(context).colorScheme.error),
                title: Text(tr('撤销链接'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                onTap: () => Navigator.pop(context, 'revoke'),
              ),
            if (revoked)
              ListTile(
                leading: Icon(Icons.delete_outline, color: Theme.of(context).colorScheme.error),
                title: Text(tr('删除'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                onTap: () => Navigator.pop(context, 'delete'),
              ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    final url = link.s('invite_link');
    try {
      switch (choice) {
        case 'copy':
          await Clipboard.setData(ClipboardData(text: url));
          if (mounted) showSnack(context, tr('链接已复制'));
        case 'share':
          await SharePlus.instance.share(ShareParams(text: url));
        case 'edit':
          await _edit(link);
        case 'members':
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => _LinkMembersPage(session: _s, chatId: widget.chatId, link: link),
            ),
          );
        case 'revoke':
          if (!await confirm(context, tr('撤销这个链接？'), message: tr('撤销后没人能再用它加入。'), ok: tr('撤销'), destructive: true)) return;
          await _s.send('revokeChatInviteLink', {'chat_id': widget.chatId, 'invite_link': url});
          await _load();
        case 'delete':
          await _s.send('deleteRevokedChatInviteLink', {'chat_id': widget.chatId, 'invite_link': url});
          await _load();
      }
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _deleteRevoked() async {
    if (!await confirm(context, tr('删除所有已撤销的链接？'), ok: tr('删除'), destructive: true)) return;
    try {
      await _s.send('deleteAllRevokedChatInviteLinks', {'chat_id': widget.chatId, 'creator_user_id': _s.users.myId});
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final links = _links;
    return GroupedScaffold(
      title: Text(tr('邀请链接')),
      body: links == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                SettingsGroup(
                  children: [
                    SettingsRow(icon: Icons.add_link, title: tr('新建邀请链接'), onTap: () => _edit()),
                    for (final l in links) _LinkRow(link: l, onTap: () => _act(l)),
                  ],
                ),
                if (_revoked.isNotEmpty)
                  SettingsGroup(
                    title: tr('已撤销'),
                    children: [
                      for (final l in _revoked) _LinkRow(link: l, onTap: () => _act(l)),
                      SettingsRow(title: tr('删除所有已撤销的链接'), destructive: true, centered: true, onTap: _deleteRevoked),
                    ],
                  ),
              ],
            ),
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({required this.link, required this.onTap});

  final Json link;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final expires = link.i('expiration_date');
    final expired = expires > 0 && expires * 1000 < DateTime.now().millisecondsSinceEpoch;
    final limit = link.i('member_limit');
    final details = [
      if (link.b('is_primary')) tr('主链接'),
      tr('{n} 人加入', {'n': link.i('member_count')}),
      if (limit > 0) tr('上限 {n} 人', {'n': limit}),
      if (link.b('creates_join_request')) tr('需要审核'),
      if (link.i('pending_join_request_count') > 0) tr('{n} 个待审核', {'n': link.i('pending_join_request_count')}),
      if (expires > 0) expired ? tr('已过期') : tr('{time} 过期', {'time': formatFullDate(expires)}),
    ].join(' · ');
    final name = link.s('name');
    return SettingsRow(
      icon: link.b('is_revoked') || expired ? Icons.link_off : Icons.link,
      iconColor: link.b('is_revoked') || expired ? TileColors.gray : TileColors.blue,
      title: name.isEmpty ? link.s('invite_link').replaceFirst('https://', '') : name,
      subtitle: Text(details, maxLines: 2),
      onTap: onTap,
    );
  }
}

/// Making an invite link, or changing one ([link]).
class InviteLinkEditPage extends StatefulWidget {
  const InviteLinkEditPage({super.key, required this.session, required this.chatId, this.link});

  final Session session;
  final int chatId;
  final Json? link;

  @override
  State<InviteLinkEditPage> createState() => _InviteLinkEditPageState();
}

class _InviteLinkEditPageState extends State<InviteLinkEditPage> {
  late final _name = TextEditingController(text: widget.link?.s('name') ?? '');
  late bool _approve = widget.link?.b('creates_join_request') ?? false;

  /// Seconds from now the link lasts (0: no end), or the date it had.
  late final int _expires = widget.link?.i('expiration_date') ?? 0;
  late int _limit = widget.link?.i('member_limit') ?? 0;
  bool _saving = false;

  static const _periods = [0, 3600, 86400, 7 * 86400];
  static const _limits = [0, 1, 10, 100];

  String _periodText(int seconds) => switch (seconds) {
    0 => tr('不限'),
    3600 => tr('1 小时'),
    86400 => tr('1 天'),
    _ => tr('7 天'),
  };

  /// The period chosen, while the date stays as it was until one is.
  int? _period;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final expires = _period == null ? _expires : (_period == 0 ? 0 : now + _period!);
    final params = {
      'chat_id': widget.chatId,
      'name': _name.text.trim(),
      'expiration_date': expires,
      // Telegram takes no member limit on a link that needs approval.
      'member_limit': _approve ? 0 : _limit,
      'creates_join_request': _approve,
    };
    try {
      if (widget.link == null) {
        await widget.session.send('createChatInviteLink', params);
      } else {
        await widget.session.send('editChatInviteLink', {...params, 'invite_link': widget.link!.s('invite_link')});
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = _period ?? (_expires == 0 ? 0 : null);
    return GroupedScaffold(
      title: Text(widget.link == null ? tr('新建邀请链接') : tr('编辑邀请链接')),
      actions: [TextButton(onPressed: _saving ? null : _save, child: Text(widget.link == null ? tr('创建') : tr('保存')))],
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          SettingsGroup(
            title: tr('名称'),
            children: [
              GroupedContent(
                child: TextField(
                  controller: _name,
                  maxLength: 32,
                  decoration: InputDecoration(hintText: tr('链接名称（可以不填）'), border: InputBorder.none, filled: false, isDense: true, counterText: ''),
                ),
              ),
            ],
          ),
          SettingsGroup(
            children: [
              SettingsRow(
                title: tr('需要管理员审核'),
                trailing: Switch.adaptive(value: _approve, onChanged: (v) => setState(() => _approve = v)),
                onTap: () => setState(() => _approve = !_approve),
              ),
            ],
          ),
          SettingsGroup(
            title: tr('有效期'),
            footer: _period == null && _expires > 0 ? tr('现在 {time} 过期', {'time': formatFullDate(_expires)}) : null,
            children: [
              GroupedContent(
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final p in _periods) ChoiceChip(label: Text(_periodText(p)), selected: current == p, onSelected: (_) => setState(() => _period = p)),
                  ],
                ),
              ),
            ],
          ),
          if (!_approve)
            SettingsGroup(
              title: tr('人数上限'),
              children: [
                GroupedContent(
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final n in _limits)
                        ChoiceChip(label: Text(n == 0 ? tr('不限') : '$n'), selected: _limit == n, onSelected: (_) => setState(() => _limit = n)),
                    ],
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _LinkMembersPage extends StatefulWidget {
  const _LinkMembersPage({required this.session, required this.chatId, required this.link});

  final Session session;
  final int chatId;
  final Json link;

  @override
  State<_LinkMembersPage> createState() => _LinkMembersPageState();
}

class _LinkMembersPageState extends State<_LinkMembersPage> {
  List<Json>? _members;

  @override
  void initState() {
    super.initState();
    widget.session
        .send('getChatInviteLinkMembers', {
          'chat_id': widget.chatId,
          'invite_link': widget.link.s('invite_link'),
          'only_with_expired_subscription': false,
          'offset_member': null,
          'limit': 100,
        })
        .then((r) => mounted ? setState(() => _members = r.l('members')) : null, onError: (_) => mounted ? setState(() => _members = const []) : null);
  }

  @override
  Widget build(BuildContext context) {
    final members = _members;
    final s = widget.session;
    return Scaffold(
      appBar: FloatingAppBar(title: Text(tr('通过链接加入的人'))),
      body: members == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : members.isEmpty
          ? CenteredMessage(icon: Icons.people_outline, title: tr('还没有人通过这个链接加入'))
          : ListView(
              children: [
                for (final m in members)
                  ListTile(
                    leading: UserAvatar(session: s, userId: m.i('user_id'), size: 40),
                    title: Text(userDisplayName(s.users.users[m.i('user_id')])),
                    subtitle: Text(tr('{time} 加入', {'time': formatFullDate(m.i('joined_chat_date'))})),
                  ),
              ],
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// Admin log

/// What admins (and the chat's own goings-on) did in the last 48 hours, as
/// Telegram keeps it: newest first.
class AdminLogPage extends StatefulWidget {
  const AdminLogPage({super.key, required this.session, required this.chatId});

  final Session session;
  final int chatId;

  @override
  State<AdminLogPage> createState() => _AdminLogPageState();
}

class _AdminLogPageState extends State<AdminLogPage> {
  final List<Json> _events = [];
  bool _loading = false;
  bool _done = false;

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _more();
  }

  Future<void> _more() async {
    if (_loading || _done) return;
    setState(() => _loading = true);
    try {
      final r = await _s.send('getChatEventLog', {
        'chat_id': widget.chatId,
        'query': '',
        'from_event_id': _events.isEmpty ? 0 : _events.last['id'],
        'limit': 50,
        'filters': null,
        'user_ids': const <int>[],
      });
      final got = r.l('events');
      if (!mounted) return;
      setState(() {
        _events.addAll(got);
        _done = got.isEmpty;
      });
    } catch (e) {
      _done = true;
      if (mounted) showSnack(context, describeError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: FloatingAppBar(title: Text(tr('操作日志'))),
      body: _events.isEmpty
          ? (_loading ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5)) : CenteredMessage(icon: Icons.history, title: tr('最近 48 小时没有记录')))
          : NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n.metrics.extentAfter < 400) _more();
                return false;
              },
              child: ListView.separated(
                itemCount: _events.length,
                separatorBuilder: (_, _) => const Divider(height: 0.5, indent: 68),
                itemBuilder: (context, i) {
                  final e = _events[i];
                  final action = e.o('action') ?? const <String, dynamic>{};
                  final message = chatEventMessage(action);
                  return ListTile(
                    leading: SenderAvatar(session: _s, sender: e.o('member_id'), size: 40),
                    title: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: senderName(_s, e.o('member_id')),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          TextSpan(text: ' ${chatEventText(_s, action)}'),
                        ],
                      ),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (message != null) Text(messagePreview(_s, message), maxLines: 3, overflow: TextOverflow.ellipsis),
                        Text(formatFullDate(e.i('date')), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  );
                },
              ),
            ),
    );
  }
}

/// The message an event is about, if any: the old text of an edit, the deleted one…
Json? chatEventMessage(Json action) => switch (action.type) {
  'chatEventMessageEdited' => action.o('old_message'),
  'chatEventMessageDeleted' || 'chatEventMessagePinned' || 'chatEventMessageUnpinned' || 'chatEventPollStopped' => action.o('message'),
  _ => null,
};

/// What happened, after the name of who did it.
String chatEventText(Session s, Json a) {
  String user(String key) => userDisplayName(s.users.users[a.i(key)]);
  String status(String key) => a.o(key)?.type ?? '';
  switch (a.type) {
    case 'chatEventMessageEdited':
      return tr('编辑了消息，原来是：');
    case 'chatEventMessageDeleted':
      return tr('删除了消息：');
    case 'chatEventMessagePinned':
      return tr('置顶了消息：');
    case 'chatEventMessageUnpinned':
      return tr('取消置顶：');
    case 'chatEventPollStopped':
      return tr('结束了投票：');
    case 'chatEventMemberJoined':
      return tr('加入了');
    case 'chatEventMemberJoinedByInviteLink':
      return tr('通过邀请链接加入了');
    case 'chatEventMemberJoinedByRequest':
      return tr('申请后被同意加入了');
    case 'chatEventMemberLeft':
      return tr('退出了');
    case 'chatEventMemberInvited':
      return tr('邀请了 {name}', {'name': user('user_id')});
    case 'chatEventMemberPromoted':
      final was = status('old_status'), now = status('new_status');
      if (now == 'chatMemberStatusAdministrator' && was != 'chatMemberStatusAdministrator') return tr('把 {name} 设为管理员', {'name': user('user_id')});
      if (now != 'chatMemberStatusAdministrator' && now != 'chatMemberStatusCreator') return tr('撤销了 {name} 的管理员身份', {'name': user('user_id')});
      return tr('修改了 {name} 的管理员权限', {'name': user('user_id')});
    case 'chatEventMemberRestricted':
      final who = senderName(s, a.o('member_id'));
      return switch (status('new_status')) {
        'chatMemberStatusBanned' => tr('封禁了 {name}', {'name': who}),
        'chatMemberStatusRestricted' => tr('限制了 {name}', {'name': who}),
        _ => tr('解除了对 {name} 的限制', {'name': who}),
      };
    case 'chatEventTitleChanged':
      return tr('把名称改为「{title}」', {'title': a.s('new_title')});
    case 'chatEventDescriptionChanged':
      return tr('修改了简介');
    case 'chatEventPhotoChanged':
      return a.o('new_photo') == null ? tr('删除了头像') : tr('更换了头像');
    case 'chatEventUsernameChanged':
      return a.s('new_username').isEmpty ? tr('取消了公开链接') : tr('把公开链接改为 @{name}', {'name': a.s('new_username')});
    case 'chatEventPermissionsChanged':
      return tr('修改了成员权限');
    case 'chatEventSlowModeDelayChanged':
      final n = a.i('new_slow_mode_delay');
      return n == 0 ? tr('关闭了慢速模式') : tr('把慢速模式设为每 {n} 秒一条', {'n': n});
    case 'chatEventMessageAutoDeleteTimeChanged':
      final n = a.i('new_message_auto_delete_time');
      return n == 0 ? tr('关闭了消息自动删除') : tr('把消息自动删除设为 {time}', {'time': ttlText(n)});
    case 'chatEventInviteLinkEdited':
      return tr('编辑了邀请链接');
    case 'chatEventInviteLinkRevoked':
      return tr('撤销了邀请链接');
    case 'chatEventInviteLinkDeleted':
      return tr('删除了邀请链接');
    case 'chatEventInvitesToggled':
      return a.b('can_invite_users') ? tr('允许成员邀请别人') : tr('不再允许成员邀请别人');
    case 'chatEventHasProtectedContentToggled':
      return a.b('has_protected_content') ? tr('禁止了保存和转发内容') : tr('允许保存和转发内容');
    case 'chatEventSignMessagesToggled':
      return a.b('sign_messages') ? tr('开启了发帖署名') : tr('关闭了发帖署名');
    case 'chatEventIsAllHistoryAvailableToggled':
      return a.b('is_all_history_available') ? tr('让新成员能看到以前的消息') : tr('让新成员看不到以前的消息');
    case 'chatEventLinkedChatChanged':
      return tr('更换了关联的讨论组');
    case 'chatEventStickerSetChanged':
      return tr('更换了群贴纸包');
    case 'chatEventAvailableReactionsChanged':
      return tr('修改了可以用的表情回应');
    case 'chatEventVideoChatCreated':
      return tr('开始了语音聊天');
    case 'chatEventVideoChatEnded':
      return tr('结束了语音聊天');
    default:
      return tr('做了其他修改');
  }
}
