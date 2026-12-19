import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../chat/group_manage.dart' show UserPickerPage;
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';
import '../widgets/glass.dart';

/// One Telegram privacy setting and which base choices it offers.
class _Setting {
  const _Setting(this.type, this.title, this.question, {this.nobody = true, this.premiumOnly = false, this.icon = Icons.visibility_outlined});

  final String type;
  final String title;
  final String question;

  /// False for settings Telegram only lets you narrow to contacts.
  final bool nobody;
  final bool premiumOnly;
  final IconData icon;
}

List<_Setting> get _settings => [
  _Setting('userPrivacySettingShowPhoneNumber', tr('手机号'), tr('谁可以看到我的手机号'), icon: Icons.phone_outlined),
  _Setting('userPrivacySettingAllowFindingByPhoneNumber', tr('通过手机号找到我'), tr('谁可以用我的手机号搜到我'), nobody: false, icon: Icons.person_search_outlined),
  _Setting('userPrivacySettingShowStatus', tr('最后上线时间'), tr('谁可以看到我的在线状态和最后上线时间'), icon: Icons.access_time),
  _Setting('userPrivacySettingShowProfilePhoto', tr('头像'), tr('谁可以看到我的头像'), icon: Icons.account_circle_outlined),
  _Setting('userPrivacySettingShowBio', tr('简介'), tr('谁可以看到我的简介'), icon: Icons.info_outline),
  _Setting('userPrivacySettingShowBirthdate', tr('生日'), tr('谁可以看到我的生日'), icon: Icons.cake_outlined),
  _Setting('userPrivacySettingShowLinkInForwardedMessages', tr('转发来源'), tr('别人转发我的消息时，谁可以点回我的账号'), icon: Icons.shortcut),
  _Setting('userPrivacySettingAllowCalls', tr('通话'), tr('谁可以给我打语音或视频电话'), icon: Icons.call_outlined),
  _Setting('userPrivacySettingAllowPeerToPeerCalls', tr('通话直连'), tr('和谁通话时可以直接连接（对方会看到你的 IP 地址）'), icon: Icons.swap_horiz),
  _Setting('userPrivacySettingAllowChatInvites', tr('群组邀请'), tr('谁可以把我拉进群组和频道'), icon: Icons.group_add_outlined),
  _Setting('userPrivacySettingAllowPrivateVoiceAndVideoNoteMessages', tr('语音消息'), tr('谁可以给我发语音和视频留言'), premiumOnly: true, icon: Icons.mic_none),
];

const _allowAll = 'userPrivacySettingRuleAllowAll';
const _allowContacts = 'userPrivacySettingRuleAllowContacts';
const _restrictAll = 'userPrivacySettingRuleRestrictAll';
const _allowUsers = 'userPrivacySettingRuleAllowUsers';
const _restrictUsers = 'userPrivacySettingRuleRestrictUsers';
const _baseTypes = {_allowAll, _allowContacts, _restrictAll};

/// The base choice of a rule list (everything else in it is an exception).
String _baseOf(List<Json> rules) {
  for (final r in rules) {
    if (_baseTypes.contains(r.type)) return r.type;
  }
  return _restrictAll;
}

String _baseLabel(String base) => switch (base) {
  _allowAll => tr('所有人'),
  _allowContacts => tr('我的联系人'),
  _ => tr('没有人'),
};

List<int> _usersIn(List<Json> rules, String type) => [
  for (final r in rules)
    if (r.type == type) ...r.li('user_ids'),
];

String _summary(List<Json> rules) {
  final allow = _usersIn(rules, _allowUsers).length, deny = _usersIn(rules, _restrictUsers).length;
  final extra = [if (allow > 0) '+$allow', if (deny > 0) '-$deny'].join(' ');
  return extra.isEmpty ? _baseLabel(_baseOf(rules)) : paren(_baseLabel(_baseOf(rules)), extra);
}

/// Rebuilds a rule list: exceptions first (Telegram applies the first matching rule),
/// then the base choice. Rules this page does not edit (chat members, bots...) are kept.
List<Json> _compose(List<Json> old, {required String base, required List<int> allow, required List<int> deny}) {
  final kept = [
    for (final r in old)
      if (!_baseTypes.contains(r.type) && r.type != _allowUsers && r.type != _restrictUsers) r,
  ];
  return [
    if (deny.isNotEmpty && base != _restrictAll) {'@type': _restrictUsers, 'user_ids': deny},
    if (allow.isNotEmpty && base != _allowAll) {'@type': _allowUsers, 'user_ids': allow},
    ...kept,
    {'@type': base},
  ];
}

/// The privacy setup CCGram sets in one tap: the phone number seen by nobody and
/// found by contacts only; the birthday, calls, direct calls (which show the IP
/// address) and group invites for contacts; everything else open to all.
const _presetBases = {
  'userPrivacySettingShowPhoneNumber': _restrictAll,
  'userPrivacySettingAllowFindingByPhoneNumber': _allowContacts,
  'userPrivacySettingShowBirthdate': _allowContacts,
  'userPrivacySettingAllowCalls': _allowContacts,
  'userPrivacySettingAllowPeerToPeerCalls': _allowContacts,
  'userPrivacySettingAllowChatInvites': _allowContacts,
};

/// What the preset sets, a line per setting, in the order of the privacy page.
List<String> privacyPresetLines({required bool premium}) => [
  for (final s in _settings)
    if (!s.premiumOnly || premium) colon(s.title, _baseLabel(_presetBases[s.type] ?? _allowAll)),
];

/// Sets the preset, keeping each setting's always-allow and never-allow lists where
/// they still mean something. Returns, for each setting that could not be set, its
/// title and why.
Future<List<String>> applyPrivacyPreset(Session s) async {
  final premium = s.users.myUser?.b('is_premium') ?? false;
  final failed = <String>[];
  for (final setting in _settings) {
    if (setting.premiumOnly && !premium) continue;
    final kind = {'@type': setting.type};
    try {
      final old = (await s.send('getUserPrivacySettingRules', {'setting': kind})).l('rules');
      final rules = _compose(old, base: _presetBases[setting.type] ?? _allowAll, allow: _usersIn(old, _allowUsers), deny: _usersIn(old, _restrictUsers));
      await s.send('setUserPrivacySettingRules', {
        'setting': kind,
        'rules': {'@type': 'userPrivacySettingRules', 'rules': rules},
      });
    } catch (e) {
      failed.add(colon(setting.title, describeError(e)));
    }
  }
  return failed;
}

/// Everyone on the block list (people, bots and chats), page by page.
Future<List<Json>> blockedSenders(Session s) async {
  final all = <Json>[];
  while (true) {
    final r = await s.send('getBlockedMessageSenders', {
      'block_list': {'@type': 'blockListMain'},
      'offset': all.length,
      'limit': 100,
    });
    final page = r.l('senders');
    all.addAll(page);
    if (page.isEmpty || all.length >= r.i('total_count')) return all;
  }
}

/// Unblocks [senders] one by one. Stops at the first refusal (such as being asked
/// to slow down) and says why, with how many were unblocked by then.
Future<({int done, String? error})> unblockAll(Session s, List<Json> senders) async {
  var done = 0;
  for (final sender in senders) {
    try {
      await setBlocked(s, sender, false);
      done++;
    } catch (e) {
      return (done: done, error: describeError(e));
    }
  }
  return (done: done, error: null);
}

// ---------------------------------------------------------------------------

class PrivacyPage extends StatefulWidget {
  const PrivacyPage({super.key, required this.session});

  final Session session;

  @override
  State<PrivacyPage> createState() => _PrivacyPageState();
}

class _PrivacyPageState extends State<PrivacyPage> {
  final Map<String, List<Json>> _rules = {};
  int? _blocked;
  int? _ttlDays;
  Json? _readDate;
  Json? _newChats;
  int? _autoDelete;
  Json? _archive;

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    for (final setting in _settings) {
      _s
          .send('getUserPrivacySettingRules', {
            'setting': {'@type': setting.type},
          })
          .then((r) {
            if (mounted) setState(() => _rules[setting.type] = r.l('rules'));
          }, onError: (_) {});
    }
    _loadBlocked();
    _s.send('getAccountTtl').then((r) {
      if (mounted) setState(() => _ttlDays = r.i('days'));
    }, onError: (_) {});
    _s.send('getReadDatePrivacySettings').then((r) {
      if (mounted) setState(() => _readDate = r);
    }, onError: (_) {});
    _s.send('getNewChatPrivacySettings').then((r) {
      if (mounted) setState(() => _newChats = r);
    }, onError: (_) {});
    _s.send('getDefaultMessageAutoDeleteTime').then((r) {
      if (mounted) setState(() => _autoDelete = r.i('time'));
    }, onError: (_) {});
    _s.send('getArchiveChatListSettings').then((r) {
      if (mounted) setState(() => _archive = r);
    }, onError: (_) {});
  }

  /// Saves a setting kept as one TDLib object: shown changed at once, put back
  /// if Telegram refuses.
  Future<void> _save(String method, String field, Json value, Json? old, void Function(Json? v) set) async {
    set(value);
    try {
      await _s.send(method, {field: value});
    } catch (e) {
      if (!mounted) return;
      set(old);
      showSnack(context, describeError(e));
    }
  }

  Future<void> _pickNewChats() async {
    final premium = _s.users.myUser?.b('is_premium') ?? false;
    final everyone = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(tr('所有人')), onTap: () => Navigator.pop(context, true)),
            ListTile(
              title: Text(tr('只有联系人和 Premium 用户')),
              subtitle: premium ? null : Text(tr('需要 Telegram Premium')),
              onTap: () => Navigator.pop(context, false),
            ),
          ],
        ),
      ),
    );
    if (everyone == null || !mounted) return;
    if (!everyone && !premium) {
      showSnack(context, tr('这项设置需要 Telegram Premium'));
      return;
    }
    await _save(
      'setNewChatPrivacySettings',
      'settings',
      {
        '@type': 'newChatPrivacySettings',
        'allow_new_chats_from_unknown_users': everyone,
        'incoming_paid_message_star_count': _newChats?.i('incoming_paid_message_star_count') ?? 0,
      },
      _newChats,
      (v) => setState(() => _newChats = v),
    );
  }

  static String _autoDeleteLabel(int seconds) => seconds == 0 ? tr('关闭') : ttlText(seconds);

  Future<void> _pickAutoDelete() async {
    const options = [0, 86400, 7 * 86400, 31 * 86400];
    final picked = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(tr('新开始的私聊和你建的群，消息多久后自动删除'))),
            for (final o in options)
              ListTile(
                title: Text(_autoDeleteLabel(o)),
                trailing: o == _autoDelete ? Icon(Icons.check, color: Theme.of(context).colorScheme.primary) : null,
                onTap: () => Navigator.pop(context, o),
              ),
          ],
        ),
      ),
    );
    if (picked == null || picked == _autoDelete || !mounted) return;
    final old = _autoDelete;
    setState(() => _autoDelete = picked);
    try {
      await _s.send('setDefaultMessageAutoDeleteTime', {
        'message_auto_delete_time': {'@type': 'messageAutoDeleteTime', 'time': picked},
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _autoDelete = old);
      showSnack(context, describeError(e));
    }
  }

  void _setArchive(String key, bool on) => _save(
    'setArchiveChatListSettings',
    'settings',
    {...?_archive, '@type': 'archiveChatListSettings', key: on},
    _archive,
    (v) => setState(() => _archive = v),
  );

  void _loadBlocked() {
    _s
        .send('getBlockedMessageSenders', {
          'block_list': {'@type': 'blockListMain'},
          'offset': 0,
          'limit': 1,
        })
        .then((r) {
          if (mounted) setState(() => _blocked = r.i('total_count'));
        }, onError: (_) {});
  }

  static String _ttlLabel(int days) {
    if (days >= 360 && days % 30 != 0) return tr('{v} 年', {'v': (days / 365).round()});
    final months = (days / 30).round();
    return months >= 12 && months % 12 == 0 ? tr('{v} 年', {'v': months ~/ 12}) : tr('{months} 个月', {'months': months});
  }

  Future<void> _pickTtl() async {
    const options = [30, 90, 180, 365, 548, 730];
    final days = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(tr('多久不登录后自动注销账号'))),
            for (final d in options)
              ListTile(
                title: Text(_ttlLabel(d)),
                trailing: d == _ttlDays ? Icon(Icons.check, color: Theme.of(context).colorScheme.primary) : null,
                onTap: () => Navigator.pop(context, d),
              ),
          ],
        ),
      ),
    );
    if (days == null || days == _ttlDays || !mounted) return;
    try {
      await _s.send('setAccountTtl', {
        'ttl': {'@type': 'accountTtl', 'days': days},
      });
      if (mounted) setState(() => _ttlDays = days);
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final premium = _s.users.myUser?.b('is_premium') ?? false;
    return GroupedScaffold(
      title: Text(tr('隐私')),
      body: ListView(
        children: [
          SettingsGroup(
            title: tr('谁可以…'),
            dividerIndent: 16,
            children: [
              for (final setting in _settings)
                if (!setting.premiumOnly || premium)
                  SettingsRow(
                    title: setting.title,
                    value: Text(_rules[setting.type] == null ? '…' : _summary(_rules[setting.type]!)),
                    onTap: _rules[setting.type] == null
                        ? null
                        : () async {
                            final updated = await Navigator.push<List<Json>>(
                              context,
                              MaterialPageRoute(
                                builder: (_) => _RulePage(session: _s, setting: setting, rules: _rules[setting.type]!),
                              ),
                            );
                            if (updated != null && mounted) setState(() => _rules[setting.type] = updated);
                          },
                  ),
            ],
          ),
          SettingsGroup(
            title: tr('消息'),
            footer: tr('关掉「显示已读时间」后，你也看不到别人什么时候读了你的消息。'),
            children: [
              SettingsRow(
                title: tr('显示已读时间'),
                trailing: Switch.adaptive(
                  value: _readDate?.b('show_read_date') ?? true,
                  onChanged: _readDate == null
                      ? null
                      : (on) => _save(
                          'setReadDatePrivacySettings',
                          'settings',
                          {'@type': 'readDatePrivacySettings', 'show_read_date': on},
                          _readDate,
                          (v) => setState(() => _readDate = v),
                        ),
                ),
              ),
              SettingsRow(
                title: tr('谁能给我发新消息'),
                value: Text(_newChats == null ? '…' : (_newChats!.b('allow_new_chats_from_unknown_users') ? tr('所有人') : tr('联系人和 Premium 用户'))),
                onTap: _newChats == null ? null : _pickNewChats,
              ),
              SettingsRow(
                title: tr('新聊天自动删除消息'),
                value: Text(_autoDelete == null ? '…' : _autoDeleteLabel(_autoDelete!)),
                onTap: _autoDelete == null ? null : _pickAutoDelete,
              ),
            ],
          ),
          if (_archive != null)
            SettingsGroup(
              title: tr('归档'),
              children: [
                SettingsRow(
                  title: tr('自动归档并静音陌生人的新聊天'),
                  trailing: Switch.adaptive(
                    value: _archive!.b('archive_and_mute_new_chats_from_unknown_users'),
                    onChanged: (on) => _setArchive('archive_and_mute_new_chats_from_unknown_users', on),
                  ),
                ),
                SettingsRow(
                  title: tr('有新消息的聊天仍留在归档'),
                  trailing: Switch.adaptive(
                    value: _archive!.b('keep_unmuted_chats_archived'),
                    onChanged: (on) => _setArchive('keep_unmuted_chats_archived', on),
                  ),
                ),
                SettingsRow(
                  title: tr('文件夹里的聊天也留在归档'),
                  trailing: Switch.adaptive(
                    value: _archive!.b('keep_chats_from_folders_archived'),
                    onChanged: (on) => _setArchive('keep_chats_from_folders_archived', on),
                  ),
                ),
              ],
            ),
          SettingsGroup(
            title: tr('黑名单'),
            children: [
              SettingsRow(
                title: tr('已拉黑的用户'),
                value: Text(_blocked == null ? '…' : (_blocked == 0 ? tr('无') : tr('{blocked} 人', {'blocked': _blocked}))),
                onTap: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => BlockedPage(session: _s)));
                  _loadBlocked();
                },
              ),
            ],
          ),
          SettingsGroup(
            title: tr('账号'),
            footer: tr('超过这个时间没有登录，账号和全部数据会被删除。'),
            children: [
              SettingsRow(title: tr('长期不登录自动注销'), value: Text(_ttlDays == null ? '…' : _ttlLabel(_ttlDays!)), onTap: _ttlDays == null ? null : _pickTtl),
            ],
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------

/// Base choice plus "always allow" / "never allow" lists for one privacy setting.
/// Pops with the saved rules.
class _RulePage extends StatefulWidget {
  const _RulePage({required this.session, required this.setting, required this.rules});

  final Session session;
  final _Setting setting;
  final List<Json> rules;

  @override
  State<_RulePage> createState() => _RulePageState();
}

class _RulePageState extends State<_RulePage> {
  late String _base = _baseOf(widget.rules);
  late List<int> _allow = _usersIn(widget.rules, _allowUsers);
  late List<int> _deny = _usersIn(widget.rules, _restrictUsers);
  bool _saving = false;

  Session get _s => widget.session;

  Future<void> _save() async {
    setState(() => _saving = true);
    final rules = _compose(widget.rules, base: _base, allow: _allow, deny: _deny);
    try {
      await _s.send('setUserPrivacySettingRules', {
        'setting': {'@type': widget.setting.type},
        'rules': {'@type': 'userPrivacySettingRules', 'rules': rules},
      });
      if (mounted) Navigator.pop(context, rules);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showSnack(context, describeError(e));
      }
    }
  }

  Future<void> _editList({required bool allow}) async {
    final list = allow ? _allow : _deny;
    final updated = await Navigator.push<List<int>>(
      context,
      MaterialPageRoute(
        builder: (_) => _UserListPage(session: _s, title: allow ? tr('总是允许') : tr('永不允许'), users: list),
      ),
    );
    if (updated == null || !mounted) return;
    setState(() {
      if (allow) {
        _allow = updated;
        _deny = _deny.where((id) => !updated.contains(id)).toList();
      } else {
        _deny = updated;
        _allow = _allow.where((id) => !updated.contains(id)).toList();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final options = [_allowAll, _allowContacts, if (widget.setting.nobody) _restrictAll];
    return GroupedScaffold(
      title: Text(widget.setting.title),
      actions: [
        TextButton(
          onPressed: _saving ? null : _save,
          child: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Text(tr('保存')),
        ),
      ],
      body: ListView(
        children: [
          SettingsGroup(
            title: widget.setting.question,
            dividerIndent: 56,
            children: [
              RadioGroup<String>(
                groupValue: _base,
                onChanged: (v) {
                  if (v != null) setState(() => _base = v);
                },
                child: Column(
                  children: [for (final o in options) RadioListTile<String>(value: o, title: Text(_baseLabel(o)))],
                ),
              ),
            ],
          ),
          // One of the two lists always applies, whichever base is chosen.
          SettingsGroup(
            title: tr('例外'),
            dividerIndent: 56,
            children: [
              if (_base != _allowAll)
                ListTile(
                  leading: const Icon(Icons.person_add_alt),
                  title: Text(tr('总是允许')),
                  trailing: Text(_allow.isEmpty ? tr('添加') : tr('{n} 人', {'n': _allow.length}), style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 15)),
                  onTap: () => _editList(allow: true),
                ),
              if (_base != _restrictAll)
                ListTile(
                  leading: const Icon(Icons.person_off_outlined),
                  title: Text(tr('永不允许')),
                  trailing: Text(_deny.isEmpty ? tr('添加') : tr('{n} 人', {'n': _deny.length}), style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 15)),
                  onTap: () => _editList(allow: false),
                ),
            ],
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

/// An editable list of users. Pops with the new list.
class _UserListPage extends StatefulWidget {
  const _UserListPage({required this.session, required this.title, required this.users});

  final Session session;
  final String title;
  final List<int> users;

  @override
  State<_UserListPage> createState() => _UserListPageState();
}

class _UserListPageState extends State<_UserListPage> {
  late final List<int> _users = List.of(widget.users);

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    // Names of users TDLib has not loaded yet in this run.
    for (final id in _users) {
      if (_s.users.users[id] == null) {
        _s.send('getUser', {'user_id': id}).then((_) {
          if (mounted) setState(() {});
        }, onError: (_) {});
      }
    }
  }

  Future<void> _add() async {
    final ids = await Navigator.push<List<int>>(
      context,
      MaterialPageRoute(
        builder: (_) => UserPickerPage(session: _s, title: tr('选择用户'), exclude: _users.toSet(), confirmLabel: tr('添加')),
      ),
    );
    if (ids != null && mounted) setState(() => _users.addAll(ids));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _users);
      },
      child: Scaffold(
        appBar: FloatingAppBar(
          title: Text(widget.title),
          actions: [IconButton(icon: const Icon(Icons.person_add_alt), tooltip: tr('添加'), onPressed: _add)],
        ),
        body: _users.isEmpty
            ? CenteredMessage(
                icon: Icons.people_outline,
                title: tr('还没有添加任何人'),
                action: FilledButton.tonal(onPressed: _add, child: Text(tr('添加用户'))),
              )
            : ListView(
                children: [
                  for (final id in _users)
                    ListTile(
                      leading: UserAvatar(session: _s, userId: id, size: 40),
                      title: Text(userDisplayName(_s.users.users[id])),
                      trailing: IconButton(icon: const Icon(Icons.close, size: 20), onPressed: () => setState(() => _users.remove(id))),
                    ),
                ],
              ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------

Future<void> setBlocked(Session s, Json sender, bool blocked) => s.send('setMessageSenderBlockList', {
  'sender_id': sender,
  'block_list': blocked ? {'@type': 'blockListMain'} : null,
});

/// Everyone on the account's block list.
class BlockedPage extends StatefulWidget {
  const BlockedPage({super.key, required this.session});

  final Session session;

  @override
  State<BlockedPage> createState() => _BlockedPageState();
}

class _BlockedPageState extends State<BlockedPage> {
  List<Json>? _senders;

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await _s.send('getBlockedMessageSenders', {
        'block_list': {'@type': 'blockListMain'},
        'offset': 0,
        'limit': 200,
      });
      if (mounted) setState(() => _senders = r.l('senders'));
    } catch (e) {
      if (mounted) {
        setState(() => _senders = []);
        showSnack(context, describeError(e));
      }
    }
  }

  Future<void> _add() async {
    final ids = await Navigator.push<List<int>>(
      context,
      MaterialPageRoute(
        builder: (_) => UserPickerPage(session: _s, title: tr('拉黑用户'), confirmLabel: tr('拉黑')),
      ),
    );
    if (ids == null || !mounted) return;
    try {
      for (final id in ids) {
        await setBlocked(_s, {'@type': 'messageSenderUser', 'user_id': id}, true);
      }
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
    _load();
  }

  Future<void> _unblock(Json sender) async {
    try {
      await setBlocked(_s, sender, false);
      if (mounted) showSnack(context, tr('已解除拉黑 {senderName}', {'senderName': senderName(_s, sender)}));
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final senders = _senders;
    return Scaffold(
      appBar: FloatingAppBar(
        title: Text(tr('黑名单')),
        actions: [IconButton(icon: const Icon(Icons.person_add_disabled_outlined), tooltip: tr('拉黑用户'), onPressed: _add)],
      ),
      body: senders == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : senders.isEmpty
          ? CenteredMessage(
              icon: Icons.block,
              title: tr('黑名单是空的'),
              action: FilledButton.tonal(onPressed: _add, child: Text(tr('拉黑用户'))),
            )
          : ListView(
              children: [
                for (final sender in senders)
                  ListTile(
                    leading: SenderAvatar(session: _s, sender: sender, size: 40),
                    title: Text(senderName(_s, sender), maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: TextButton(onPressed: () => _unblock(sender), child: Text(tr('解除'))),
                  ),
              ],
            ),
    );
  }
}
