import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../chat/chat_info_page.dart';
import '../chat/chat_page.dart';
import '../chat/group_manage.dart';
import '../widgets/glass.dart';
import '../widgets/grouped.dart';
import '../widgets/phone_field.dart';
import '../widgets/td_widgets.dart';
import '../widgets/design.dart';
import '../../l10n/l10n.dart';

/// The Telegram contact list: open a chat, add, rename and remove contacts.
///
/// Shown as a tab of the home page, and with [pushed] as the "new chat" picker opened
/// from the chat list, where choosing someone replaces the picker with the chat.
class ContactsPage extends StatefulWidget {
  const ContactsPage({super.key, required this.session, this.pushed = false});

  final Session session;
  final bool pushed;

  @override
  State<ContactsPage> createState() => _ContactsPageState();
}

class _ContactsPageState extends State<ContactsPage> {
  static const _searchRow = 54.0;

  List<int> _ids = [];
  bool _loading = true;
  String? _error;
  String _query = '';
  final _search = TextEditingController();

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _s.users.contactsChanged.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _s.users.contactsChanged.removeListener(_load);
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await _s.send('getContacts');
      if (!mounted) return;
      setState(() {
        _ids = r.li('user_ids');
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = describeError(e);
        _loading = false;
      });
    }
  }

  /// Higher means "seen more recently"; people who are online come first.
  int _recency(Json? user) {
    final st = user?.o('status');
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return switch (st?.type) {
      'userStatusOnline' => now + 1000000,
      'userStatusOffline' => st!.i('was_online'),
      'userStatusRecently' => now - 3 * 86400,
      'userStatusLastWeek' => now - 7 * 86400,
      'userStatusLastMonth' => now - 30 * 86400,
      _ => 0,
    };
  }

  List<int> _visible() {
    final users = _s.users.users;
    final q = _query.toLowerCase();
    final digits = q.replaceAll(RegExp(r'[^0-9]'), '');
    final ids = [
      for (final id in _ids)
        if (id != _s.users.myId &&
            (q.isEmpty ||
                userDisplayName(users[id]).toLowerCase().contains(q) ||
                (usernameOf(users[id]) ?? '').toLowerCase().contains(q.replaceFirst('@', '')) ||
                (digits.length >= 3 && (users[id]?.s('phone_number') ?? '').contains(digits))))
          id,
    ];
    int byName(int a, int b) => userDisplayName(users[a]).toLowerCase().compareTo(userDisplayName(users[b]).toLowerCase());
    if (App.settings.contactsByName) {
      ids.sort(byName);
    } else {
      ids.sort((a, b) {
        final c = _recency(users[b]).compareTo(_recency(users[a]));
        return c != 0 ? c : byName(a, b);
      });
    }
    return ids;
  }

  /// Held while a chat is being opened, so a double tap opens it once.
  bool _opening = false;

  Future<void> _open(int userId) async {
    if (_opening) return;
    _opening = true;
    try {
      final chat = await _s.send('createPrivateChat', {'user_id': userId, 'force': false});
      if (!mounted) return;
      final route = MaterialPageRoute<void>(
        builder: (_) => ChatPage(session: _s, chatId: chat.i('id')),
      );
      widget.pushed ? Navigator.pushReplacement(context, route) : Navigator.push(context, route);
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    } finally {
      _opening = false;
    }
  }

  Future<void> _openProfile(int userId) async {
    try {
      final chat = await _s.send('createPrivateChat', {'user_id': userId, 'force': false});
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatInfoPage(session: _s, chatId: chat.i('id')),
        ),
      );
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _showActions(int userId) async {
    HapticFeedback.mediumImpact();
    final user = _s.users.users[userId];
    final details = [
      if (user != null && user.s('phone_number').isNotEmpty) '+${user.s('phone_number')}',
      if (usernameOf(user) != null) '@${usernameOf(user)}',
    ].join(' · ');
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: UserAvatar(session: _s, userId: userId, size: 40),
              title: Text(userDisplayName(user), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: details.isEmpty ? null : Text(details),
            ),
            const Divider(),
            ListTile(leading: const Icon(Icons.chat_bubble_outline), title: Text(tr('发消息')), onTap: () => Navigator.pop(context, 'chat')),
            ListTile(leading: const Icon(Icons.person_outline), title: Text(tr('查看资料')), onTap: () => Navigator.pop(context, 'profile')),
            ListTile(leading: const Icon(Icons.edit_outlined), title: Text(tr('修改备注名')), onTap: () => Navigator.pop(context, 'rename')),
            ListTile(
              leading: Icon(Icons.person_remove_outlined, color: Theme.of(context).colorScheme.error),
              title: Text(tr('删除联系人'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
              onTap: () => Navigator.pop(context, 'remove'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'chat':
        await _open(userId);
      case 'profile':
        await _openProfile(userId);
      case 'rename':
        await editContactName(context, _s, userId);
      case 'remove':
        await removeContact(context, _s, userId);
    }
  }

  void _toggleSort() => setState(() => App.settings.contactsByName = !App.settings.contactsByName);

  List<Widget> _shortcuts() => [
    ListTile(
      leading: const IconAvatar(icon: Icons.person_add_alt_1_outlined, color: TileColors.orange, size: 44),
      title: Text(tr('添加联系人')),
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => AddContactPage(session: _s))),
    ),
    ListTile(
      leading: const IconAvatar(icon: Icons.group_add_outlined, color: TileColors.green, size: 44),
      title: Text(tr('新建群组')),
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => NewChatPage(session: _s, channel: false))),
    ),
    ListTile(
      leading: const IconAvatar(icon: Icons.campaign_outlined, color: TileColors.blue, size: 44),
      title: Text(tr('新建频道')),
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => NewChatPage(session: _s, channel: true))),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final byName = App.settings.contactsByName;
    final ids = _visible();
    final searching = _query.isNotEmpty;

    final Widget body;
    if (_loading) {
      body = const Center(child: CircularProgressIndicator(strokeWidth: 2.5));
    } else if (searching && ids.isEmpty) {
      body = CenteredMessage(icon: Icons.person_search_outlined, title: tr('没有匹配的联系人'));
    } else {
      // Rows: shortcuts (hidden while searching), a header with the count and the
      // sort switch, then the contacts or an empty-state hint.
      final shortcuts = searching ? const <Widget>[] : _shortcuts();
      final empty = ids.isEmpty;
      body = RefreshIndicator(
        onRefresh: _load,
        edgeOffset: MediaQuery.paddingOf(context).top + kToolbarHeight + _searchRow,
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          itemCount: shortcuts.length + 1 + (empty ? 1 : ids.length),
          itemBuilder: (context, i) {
            if (i < shortcuts.length) return shortcuts[i];
            i -= shortcuts.length;
            if (i == 0) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 6, 0),
                child: Row(
                  children: [
                    Text(
                      searching ? tr('找到 {n} 位', {'n': ids.length}) : tr('联系人 · {n}', {'n': ids.length}),
                      style: theme.textTheme.labelLarge?.copyWith(color: scheme.primary, fontWeight: FontWeight.w600),
                    ),
                    const Spacer(),
                    if (!empty)
                      TextButton.icon(
                        onPressed: _toggleSort,
                        icon: const Icon(Icons.swap_vert, size: 18),
                        label: Text(byName ? tr('按姓名') : tr('按最后上线')),
                        style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                      ),
                  ],
                ),
              );
            }
            if (empty) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(24, 36, 24, 24),
                child: Column(
                  children: [
                    Icon(Icons.people_outline, size: 46, color: scheme.onSurfaceVariant),
                    const SizedBox(height: 10),
                    Text(_error ?? tr('还没有联系人'), style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
                    if (_error != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        tr('下拉可以重试。'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
              );
            }
            final id = ids[i - 1];
            return _ContactTile(key: ValueKey(id), session: _s, userId: id, onTap: () => _open(id), onLongPress: () => _showActions(id));
          },
        ),
      );
    }

    final search = Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
      child: TextField(
        controller: _search,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: tr('搜索姓名、用户名或手机号'),
          prefixIcon: const Icon(Icons.search),
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(Radii.medium), borderSide: BorderSide.none),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () {
                    _search.clear();
                    setState(() => _query = '');
                  },
                ),
        ),
        onChanged: (v) => setState(() => _query = v.trim()),
      ),
    );
    return Scaffold(
      // The contacts scroll on under the glass header.
      extendBodyBehindAppBar: true,
      appBar: GlassAppBar(
        appBar: glassAppBar(
          centerTitle: widget.pushed,
          title: widget.pushed ? Text(tr('新对话')) : Text(tr('通讯录'), style: largeTitleStyle(context)),
        ),
        bottom: search,
        bottomHeight: _searchRow,
      ),
      body: body,
    );
  }
}

class _ContactTile extends StatelessWidget {
  const _ContactTile({super.key, required this.session, required this.userId, required this.onTap, required this.onLongPress});

  final Session session;
  final int userId;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Rebuilds on its own when this person comes online or changes their name.
    return ListenableBuilder(
      listenable: session.users.userListenable(userId),
      builder: (context, _) {
        final u = session.users.users[userId];
        final online = isUserOnline(u);
        return ListTile(
          leading: Stack(
            clipBehavior: Clip.none,
            children: [
              UserAvatar(session: session, userId: userId, size: 44),
              if (online)
                Positioned(
                  right: -1,
                  bottom: -1,
                  child: Container(
                    width: 13,
                    height: 13,
                    decoration: BoxDecoration(
                      color: const Color(0xFF34C759),
                      shape: BoxShape.circle,
                      border: Border.all(color: scheme.surface, width: 2),
                    ),
                  ),
                ),
            ],
          ),
          title: Text(userDisplayName(u), maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(userStatusText(u), maxLines: 1, style: TextStyle(color: online ? scheme.primary : scheme.onSurfaceVariant)),
          onTap: onTap,
          onLongPress: onLongPress,
        );
      },
    );
  }
}

Json _importedContact({String phone = '', required String first, String last = ''}) => {
  '@type': 'importedContact',
  'phone_number': phone,
  'first_name': first,
  'last_name': last,
};

/// Asks for the name to keep for [userId] and saves it. For someone who is not a
/// contact yet this is what adds them. Returns whether anything was saved.
Future<bool> editContactName(BuildContext context, Session session, int userId) async {
  final user = session.users.users[userId];
  final adding = !(user?.b('is_contact') ?? false);
  final names = await showDialog<(String, String)>(
    context: context,
    builder: (context) => _ContactNameDialog(adding: adding, first: user?.s('first_name') ?? '', last: user?.s('last_name') ?? ''),
  );
  if (names == null || !context.mounted) return false;
  final (firstName, lastName) = names;
  if (firstName.isEmpty) {
    showSnack(context, tr('名字不能为空'));
    return false;
  }
  try {
    await session.send('addContact', {
      'user_id': userId,
      'contact': _importedContact(phone: user?.s('phone_number') ?? '', first: firstName, last: lastName),
      'share_phone_number': false,
    });
    session.users.contactsChanged.pulse();
    if (context.mounted) showSnack(context, adding ? tr('已添加为联系人') : tr('已保存'));
    return true;
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
    return false;
  }
}

/// Name fields for [editContactName]. A widget of its own so the text controllers
/// live until the dialog has finished closing.
class _ContactNameDialog extends StatefulWidget {
  const _ContactNameDialog({required this.adding, required this.first, required this.last});

  final bool adding;
  final String first;
  final String last;

  @override
  State<_ContactNameDialog> createState() => _ContactNameDialogState();
}

class _ContactNameDialogState extends State<_ContactNameDialog> {
  late final _first = TextEditingController(text: widget.first);
  late final _last = TextEditingController(text: widget.last);

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.adding ? tr('添加为联系人') : tr('修改备注名')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _first,
            autofocus: true,
            maxLength: 64,
            decoration: InputDecoration(labelText: tr('名字')),
          ),
          TextField(
            controller: _last,
            maxLength: 64,
            decoration: InputDecoration(labelText: tr('姓氏（可选）')),
          ),
          const SizedBox(height: 4),
          Text(tr('这个名字只有你自己能看到。'), style: TextStyle(fontSize: 12.5)),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
        TextButton(onPressed: () => Navigator.pop(context, (_first.text.trim(), _last.text.trim())), child: Text(widget.adding ? tr('添加') : tr('保存'))),
      ],
    );
  }
}

/// Removes [userId] from the contact list after confirming. The chat is kept.
Future<bool> removeContact(BuildContext context, Session session, int userId) async {
  final name = userDisplayName(session.users.users[userId]);
  if (!await confirm(context, tr('删除联系人「{name}」？', {'name': name}), message: tr('只是从联系人里移除，聊天记录会保留。'), ok: tr('删除'), destructive: true)) return false;
  try {
    await session.send('removeContacts', {
      'user_ids': [userId],
    });
    session.users.contactsChanged.pulse();
    if (context.mounted) showSnack(context, tr('已删除联系人'));
    return true;
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
    return false;
  }
}

/// Adds a contact by phone number or by username.
class AddContactPage extends StatefulWidget {
  const AddContactPage({super.key, required this.session});

  final Session session;

  @override
  State<AddContactPage> createState() => _AddContactPageState();
}

class _AddContactPageState extends State<AddContactPage> {
  bool _byPhone = true;
  bool _busy = false;
  bool _sharePhone = false;
  String? _error;
  final _first = TextEditingController();
  final _last = TextEditingController();
  final _phone = PhoneController();
  final _username = TextEditingController();

  Session get _s => widget.session;

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _phone.dispose();
    _username.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final first = _first.text.trim(), last = _last.text.trim();
    final username = _username.text.trim().replaceFirst('@', '').replaceFirst(RegExp(r'^https?://t\.me/'), '');
    String? problem;
    if (_byPhone && _phone.digits.length < 4) {
      problem = tr('请输入手机号');
    } else if (!_byPhone && username.length < 4) {
      problem = tr('请输入对方的用户名');
    } else if (_byPhone && first.isEmpty) {
      problem = tr('请填写名字');
    }
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final int userId;
      if (_byPhone) {
        final r = await _s.send('importContacts', {
          'contacts': [_importedContact(phone: _phone.fullNumber, first: first, last: last)],
        });
        userId = r.li('user_ids').firstOrNull ?? 0;
        if (userId == 0) {
          if (mounted) setState(() => _error = tr('这个手机号还没有注册 Telegram，或者对方不允许通过手机号找到自己。'));
          return;
        }
        if (_sharePhone) await _s.send('sharePhoneNumber', {'user_id': userId});
      } else {
        final chat = await _s.send('searchPublicChat', {'username': username});
        final type = chat.o('type');
        if (type?.type != 'chatTypePrivate') {
          if (mounted) setState(() => _error = tr('@{username} 不是个人账号，不能加为联系人。', {'username': username}));
          return;
        }
        userId = type!.i('user_id');
        final user = _s.users.users[userId];
        if (user?.o('type')?.type == 'userTypeBot') {
          if (mounted) setState(() => _error = tr('@{username} 是机器人，不能加为联系人。', {'username': username}));
          return;
        }
        await _s.send('addContact', {
          'user_id': userId,
          'contact': _importedContact(
            phone: user?.s('phone_number') ?? '',
            first: first.isNotEmpty ? first : (user?.s('first_name') ?? username),
            last: first.isNotEmpty ? last : (user?.s('last_name') ?? ''),
          ),
          'share_phone_number': _sharePhone,
        });
      }
      _s.users.contactsChanged.pulse();
      if (!mounted) return;
      showSnack(context, tr('已添加 {userDisplayName}', {'userDisplayName': userDisplayName(_s.users.users[userId])}));
      Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _error = e is TdError && e.code == 404 ? tr('没有找到这个用户') : describeError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: FloatingAppBar(title: Text(tr('添加联系人'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: true, icon: Icon(Icons.phone_outlined), label: Text(tr('手机号'))),
              ButtonSegment(value: false, icon: Icon(Icons.alternate_email), label: Text(tr('用户名'))),
            ],
            selected: {_byPhone},
            onSelectionChanged: (v) => setState(() {
              _byPhone = v.first;
              _error = null;
            }),
          ),
          const SizedBox(height: 16),
          if (_byPhone)
            PhoneField(key: const ValueKey('phone'), controller: _phone, readOnly: _busy, textInputAction: TextInputAction.next)
          else
            TextField(
              key: const ValueKey('username'),
              controller: _username,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.none,
              decoration: InputDecoration(labelText: tr('用户名'), prefixText: '@'),
            ),
          const SizedBox(height: 12),
          TextField(
            controller: _first,
            maxLength: 64,
            decoration: InputDecoration(labelText: _byPhone ? tr('名字') : tr('名字（可选，留空则用对方的名字）')),
          ),
          TextField(
            controller: _last,
            maxLength: 64,
            decoration: InputDecoration(labelText: tr('姓氏（可选）')),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('把我的手机号分享给对方')),
            value: _sharePhone,
            onChanged: (v) => setState(() => _sharePhone = v),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 8),
              child: Text(_error!, style: TextStyle(color: scheme.error)),
            ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('添加')),
          ),
        ],
      ),
    );
  }
}
