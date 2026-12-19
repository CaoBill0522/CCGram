import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:share_plus/share_plus.dart';

import '../../app.dart';
import '../../core/account_age.dart';
import '../../core/custom_emoji.dart';
import '../../core/calls.dart';
import '../../core/content_restrictions.dart';
import '../../core/dc.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/settings.dart';
import '../../td/td_json.dart';
import '../home/chat_list.dart';
import '../mini_apps/mini_apps.dart';
import '../home/contacts_page.dart' show editContactName, removeContact;
import '../settings/privacy_page.dart' show setBlocked;
import '../stats/statistics_page.dart';
import 'boost_page.dart';
import 'chat_theme.dart';
import 'profile_extras.dart';
import '../widgets/sensitive_cover.dart';
import '../widgets/custom_emoji.dart';
import '../widgets/td_widgets.dart';
import 'group_manage.dart';
import 'media_viewer.dart';
import 'profile_photos.dart';
import 'report.dart';
import 'secret_chat_pages.dart';
import 'stars.dart';
import '../widgets/design.dart';
import '../../l10n/l10n.dart';
import '../widgets/glass.dart';

/// Profile of a user, group or channel.
class ChatInfoPage extends StatefulWidget {
  const ChatInfoPage({super.key, required this.session, required this.chatId, this.fromChat = false});

  final Session session;
  final int chatId;

  /// True when opened from this chat's own screen ("send message" just goes back).
  final bool fromChat;

  @override
  State<ChatInfoPage> createState() => _ChatInfoPageState();
}

class _ChatInfoPageState extends State<ChatInfoPage> {
  Json? _full;
  List<Json> _members = [];

  Session get _s => widget.session;

  /// Fires when this account's role in the group changes (promoted, removed...).
  Listenable get _groupListenable {
    final type = _s.chats[widget.chatId]?.o('type');
    return _s.users.groupListenable(type?.i('supergroup_id') ?? type?.i('basic_group_id') ?? 0);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _addMembers(Json chat) async {
    final existing = {
      for (final m in _members)
        if (m.o('member_id')?.type == 'messageSenderUser') m.o('member_id')!.i('user_id'),
    };
    final ids = await Navigator.push<List<int>>(
      context,
      MaterialPageRoute(
        builder: (_) => UserPickerPage(session: _s, title: isChannelChat(chat) ? tr('邀请订阅者') : tr('添加成员'), exclude: existing, confirmLabel: tr('添加')),
      ),
    );
    if (ids == null || !mounted) return;
    await addMembers(context, _s, chat, ids);
    if (mounted) _load();
  }

  Future<void> _load() async {
    final chat = await _s.chats.ensure(widget.chatId);
    final type = chat?.o('type');
    switch (type?.type) {
      case 'chatTypePrivate':
      case 'chatTypeSecret':
        _full = await _s.users.loadUserFull(type!.i('user_id'));
      case 'chatTypeBasicGroup':
        _full = await _s.users.loadBasicGroupFull(type!.i('basic_group_id'));
        _members = _full?.l('members') ?? [];
      case 'chatTypeSupergroup':
        final id = type!.i('supergroup_id');
        _full = await _s.users.loadSupergroupFull(id);
        if (_full?.b('can_get_members') ?? false) {
          try {
            final r = await _s.send('getSupergroupMembers', {
              'supergroup_id': id,
              'filter': {'@type': 'supergroupMembersFilterRecent'},
              'offset': 0,
              'limit': 100,
            });
            _members = r.l('members');
          } catch (_) {}
        }
    }
    if (mounted) setState(() {});
  }

  void _copy(String text, String what) {
    Clipboard.setData(ClipboardData(text: text));
    showSnack(context, tr('{what}已复制', {'what': what}));
  }

  Future<void> _openMember(Json member) async {
    final sender = member.o('member_id');
    if (sender == null) return;
    try {
      final chatId = sender.type == 'messageSenderUser'
          ? (await _s.send('createPrivateChat', {'user_id': sender.i('user_id'), 'force': false})).i('id')
          : sender.i('chat_id');
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatInfoPage(session: _s, chatId: chatId),
        ),
      );
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  /// Registration date and datacenter of the person this profile is about.
  /// Birthday, personal channel and gifts, from the full profile.
  List<Widget> _profileFacts(BuildContext context, Json user) {
    final full = _full;
    if (full == null) return const [];
    final birthday = birthdayText(full.o('birthdate'));
    final b = full.o('birthdate');
    final now = DateTime.now();
    final today = b != null && b.i('day') == now.day && b.i('month') == now.month;
    final channel = full.i('personal_chat_id');
    final gifts = full.i('gift_count');
    return [
      if (birthday != null)
        ListTile(leading: const Icon(Icons.cake_outlined), title: Text(today ? tr('{date}（今天生日 🎂）', {'date': birthday}) : birthday), subtitle: Text(tr('生日'))),
      if (channel != 0)
        ListenableBuilder(
          listenable: _s.chats.chatListenable(channel),
          builder: (context, _) {
            final c = _s.chats[channel];
            if (c == null) _s.post('getChat', {'chat_id': channel});
            return ListTile(
              leading: ChatAvatar(session: _s, chatId: channel, size: 40),
              title: Text(c?.s('title') ?? '…'),
              subtitle: Text(tr('个人频道')),
              onTap: c == null ? null : () => openChat(context, _s, channel),
            );
          },
        ),
      if (gifts > 0 && App.settings.shows(Tidied.gifts))
        ListTile(
          leading: const Icon(Icons.redeem_outlined),
          title: Text(tr('礼物（{n}）', {'n': gifts})),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) =>
                  ReceivedGiftsPage(session: _s, owner: {'@type': 'messageSenderUser', 'user_id': user.i('id')}, mine: user.i('id') == _s.users.myId),
            ),
          ),
        ),
    ];
  }

  List<Widget> _accountFacts(BuildContext context, Json chat, Json user) {
    final registration = reportedRegistration(chat) ?? estimateRegistration(user.i('id'));
    final dc = dcIdOfPhoto(user.o('profile_photo'));
    return [
      if (registration != null)
        ListTile(
          leading: const Icon(Icons.event_outlined),
          title: Text(registration.label),
          subtitle: Text(registration.exact ? tr('注册时间') : tr('注册时间（按用户 ID 估算）')),
          onTap: () => showSnack(context, registration.exact ? tr('这是 Telegram 提供的注册月份。') : tr('Telegram 不公开注册时间。这是根据用户 ID 的先后顺序推算的，可能相差几个月。')),
        ),
      ListTile(
        leading: const Icon(Icons.dns_outlined),
        title: Text(dc == null ? tr('未知') : 'DC$dc · ${dcLocation(dc)}'),
        subtitle: Text(dc == null ? tr('数据中心（对方没有头像或头像对你不可见，无法判断）') : tr('数据中心')),
        onTap: () => showSnack(context, tr('Telegram 把每个账号固定存放在 5 个数据中心之一，由注册时的手机号归属地决定。这里是从头像文件所在的机房判断的。')),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      appBar: FloatingAppBar(
        actions: [
          ListenableBuilder(
            listenable: Listenable.merge([_s.chats.chatListenable(widget.chatId), _groupListenable]),
            builder: (context, _) {
              final chat = _s.chats[widget.chatId];
              if (chat == null || isPrivateChat(chat)) return const SizedBox.shrink();
              final rights = ChatRights.of(_s, chat);
              // Members who cannot edit anything still get the page, for "leave".
              return TextButton(
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => EditChatPage(session: _s, chatId: widget.chatId, description: _full?.s('description') ?? ''),
                    ),
                  );
                  if (mounted) _load();
                },
                child: Text(rights.canChangeInfo || rights.isAdmin ? tr('编辑') : tr('更多')),
              );
            },
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([_s.chats.chatListenable(widget.chatId), _groupListenable]),
        builder: (context, _) {
          final chat = _s.chats[widget.chatId];
          if (chat == null) return const Center(child: CircularProgressIndicator(strokeWidth: 2.5));
          final type = chat.o('type');
          final private = isPrivateChat(chat);
          final user = private ? _s.users.users[privateUserId(chat)] : null;
          final supergroup = type?.type == 'chatTypeSupergroup' ? _s.users.supergroups[type!.i('supergroup_id')] : null;
          final username = usernameOf(user ?? supergroup);
          final muted = isChatMuted(_s, chat);
          final about = private ? (_full?.o('bio')?.s('text') ?? '') : (_full?.s('description') ?? '');
          // Basic groups carry no count in their full info; fall back to the member list.
          final memberCount = [supergroup?.i('member_count') ?? 0, _full?.i('member_count') ?? 0, _members.length].firstWhere((n) => n > 0, orElse: () => 0);
          final subtitle = private
              ? userStatusText(user)
              : (memberCount > 0 ? memberCountText(memberCount, channel: isChannelChat(chat)) : (isChannelChat(chat) ? tr('频道') : tr('群组')));

          return ListView(
            children: [
              const SizedBox(height: 8),
              Center(
                // Tapped: every photo it has had.
                child: GestureDetector(
                  onTap: () => openProfilePhotos(context, _s, widget.chatId),
                  child: ChatAvatarHero(session: _s, chatId: widget.chatId, size: 96),
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: chatTitle(_s, chat)),
                      if (emojiStatusEmojiId(chatEmojiStatus(_s, chat)) != 0)
                        WidgetSpan(
                          alignment: PlaceholderAlignment.middle,
                          child: EmojiStatusBadge(session: _s, status: chatEmojiStatus(_s, chat), size: 26, padding: const EdgeInsets.only(left: 6)),
                        ),
                    ],
                  ),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(color: isUserOnline(user) ? scheme.primary : scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              Padding(
                // Each button brings 4 of its own: 16 to the first one's edge, as the rows below.
                padding: const EdgeInsets.symmetric(horizontal: Space.page - 4),
                child: Row(
                  children: [
                    _Action(
                      icon: Icons.chat_bubble_outline,
                      label: tr('消息'),
                      onTap: () => widget.fromChat ? Navigator.pop(context) : openChat(context, _s, widget.chatId),
                    ),
                    // End-to-end encrypted chat with this person, next to the normal one.
                    if (user != null && !isSecretChat(chat) && !isSavedMessages(_s, chat) && user.o('type')?.type == 'userTypeRegular')
                      _Action(
                        icon: Icons.lock_outline,
                        label: tr('私密聊天'),
                        color: const Color(0xFF2E9E4F),
                        onTap: () async {
                          if (!await confirm(
                            context,
                            tr('和 {userDisplayName} 开始私密聊天？', {'userDisplayName': userDisplayName(user)}),
                            message: tr('端到端加密，消息只保存在双方当前这台设备上，不会同步到其他设备。'),
                            ok: tr('开始'),
                          )) {
                            return;
                          }
                          try {
                            final secret = await _s.send('createNewSecretChat', {'user_id': user.i('id')});
                            if (context.mounted) openChat(context, _s, secret.i('id'));
                          } catch (e) {
                            if (context.mounted) showSnack(context, describeError(e));
                          }
                        },
                      ),
                    if (CallService.instance.available && user != null && !isSavedMessages(_s, chat) && user.o('type')?.type == 'userTypeRegular')
                      _Action(
                        icon: Icons.call_outlined,
                        label: tr('通话'),
                        onTap: () async {
                          final error = await CallService.instance.start(_s, user.i('id'));
                          if (error != null && context.mounted) showSnack(context, error);
                        },
                      ),
                    _Action(
                      icon: muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
                      label: muted ? tr('取消静音') : tr('静音'),
                      onTap: () => toggleMuteWithPicker(context, _s, chat),
                    ),
                    _Action(
                      icon: Icons.perm_media_outlined,
                      label: tr('媒体'),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => SharedMediaPage(session: _s, chatId: widget.chatId),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // A bot's main Mini App.
              if (user != null && (user.o('type')?.b('has_main_web_app') ?? false) && !isSecretChat(chat))
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                  child: FilledButton.icon(
                    onPressed: () => openMiniApp(context, _s, botId: user.i('id'), source: MiniAppSource.main, chatId: widget.chatId),
                    icon: const Icon(Icons.apps_rounded),
                    label: Text(tr('打开应用')),
                  ),
                ),
              const SizedBox(height: 12),
              if (user != null && user.s('phone_number').isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.phone_outlined),
                  title: Text('+${user.s('phone_number')}'),
                  subtitle: Text(tr('手机号')),
                  onTap: () => _copy('+${user.s('phone_number')}', tr('手机号')),
                ),
              if (username != null)
                ListTile(
                  leading: const Icon(Icons.alternate_email),
                  title: Text('@$username'),
                  subtitle: Text(private ? tr('用户名') : 't.me/$username'),
                  onTap: () => _copy(private ? '@$username' : 'https://t.me/$username', tr('链接')),
                ),
              if (user != null) ..._profileFacts(context, user),
              if (user != null) ..._accountFacts(context, chat, user),
              if (user != null && !isSavedMessages(_s, chat) && user.o('type')?.type == 'userTypeRegular')
                ListTile(
                  leading: Icon(user.b('is_contact') ? Icons.edit_outlined : Icons.person_add_alt_1_outlined),
                  title: Text(user.b('is_contact') ? tr('修改备注名') : tr('添加为联系人')),
                  onTap: () => editContactName(context, _s, user.i('id')),
                ),
              // Paid for with Stars.
              if (user != null &&
                  App.settings.shows(Tidied.gifts) &&
                  !isSavedMessages(_s, chat) &&
                  !isSecretChat(chat) &&
                  user.o('type')?.type == 'userTypeRegular')
                ListTile(
                  leading: const Icon(Icons.card_giftcard_outlined),
                  title: Text(tr('送礼物')),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => GiftPickerPage(session: _s, userId: user.i('id')),
                    ),
                  ),
                ),
              if (user != null && user.b('is_contact') && !isSavedMessages(_s, chat))
                ListTile(leading: const Icon(Icons.person_remove_outlined), title: Text(tr('删除联系人')), onTap: () => removeContact(context, _s, user.i('id'))),
              if (user != null && !isSavedMessages(_s, chat))
                Builder(
                  builder: (context) {
                    final blocked = chat.o('block_list')?.type == 'blockListMain';
                    return ListTile(
                      leading: Icon(blocked ? Icons.lock_open_outlined : Icons.block, color: blocked ? null : scheme.error),
                      title: Text(blocked ? tr('解除拉黑') : tr('拉黑'), style: TextStyle(color: blocked ? null : scheme.error)),
                      subtitle: blocked ? Text(tr('对方目前不能给你发消息')) : null,
                      onTap: () async {
                        if (!blocked &&
                            !await confirm(
                              context,
                              tr('拉黑 {userDisplayName}？', {'userDisplayName': userDisplayName(user)}),
                              message: tr('对方将不能给你发消息，也看不到你的在线状态和头像。'),
                              ok: tr('拉黑'),
                              destructive: true,
                            )) {
                          return;
                        }
                        try {
                          await setBlocked(_s, {'@type': 'messageSenderUser', 'user_id': user.i('id')}, !blocked);
                          if (context.mounted) showSnack(context, blocked ? tr('已解除拉黑') : tr('已拉黑'));
                        } catch (e) {
                          if (context.mounted) showSnack(context, describeError(e));
                        }
                      },
                    );
                  },
                ),
              if (chat.b('can_be_reported'))
                ListTile(
                  leading: Icon(Icons.flag_outlined, color: scheme.error),
                  title: Text(tr('举报'), style: TextStyle(color: scheme.error)),
                  subtitle: Text(
                    user != null
                        ? tr('向 Telegram 举报这个用户')
                        : tr('向 Telegram 举报{isChannelChat}', {'isChannelChat': isChannelChat(chat) ? tr('这个频道') : tr('这个群组')}),
                  ),
                  onTap: () => reportToTelegram(context, _s, widget.chatId),
                ),
              if (isSecretChat(chat) && secretChatState(_s, chat) == 'secretChatStateReady') ...[
                ListTile(
                  leading: const Icon(Icons.timer_outlined),
                  title: Text(tr('阅后即焚')),
                  subtitle: Text(
                    chat.i('message_auto_delete_time') == 0 ? tr('关闭') : tr('消息在阅读 {ttlText} 后消失', {'ttlText': ttlText(chat.i('message_auto_delete_time'))}),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => pickSelfDestructTime(context, _s, chat),
                ),
                ListTile(
                  leading: const Icon(Icons.key_outlined),
                  title: Text(tr('加密密钥')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SecretKeyPage(session: _s, chat: chat),
                    ),
                  ),
                ),
              ],
              if (isSecretChat(chat) && secretChatState(_s, chat) != 'secretChatStateClosed')
                ListTile(
                  leading: Icon(Icons.lock_open, color: scheme.error),
                  title: Text(tr('结束私密聊天'), style: TextStyle(color: scheme.error)),
                  onTap: () async {
                    if (!await confirm(context, tr('结束这个私密聊天？'), message: tr('结束后双方都不能再在这个对话里发消息。'), ok: tr('结束'), destructive: true)) return;
                    try {
                      await _s.send('closeSecretChat', {'secret_chat_id': chat.o('type')!.i('secret_chat_id')});
                    } catch (e) {
                      if (context.mounted) showSnack(context, describeError(e));
                    }
                  },
                ),
              if (about.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.info_outline),
                  title: Text(about),
                  subtitle: Text(private ? tr('简介') : tr('介绍')),
                  onTap: () => _copy(about, tr('内容')),
                ),
              // A theme both sides see, in private chats with people.
              if (user != null &&
                  App.settings.shows(Tidied.chatThemes) &&
                  !isSavedMessages(_s, chat) &&
                  !isSecretChat(chat) &&
                  user.o('type')?.type == 'userTypeRegular')
                ListTile(
                  leading: const Icon(Icons.palette_outlined),
                  title: Text(tr('聊天主题')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => pickChatTheme(context, _s, widget.chatId),
                ),
              // Channels like this one.
              if (isChannelChat(chat) && App.settings.shows(Tidied.similarChannels))
                ListTile(
                  leading: const Icon(Icons.podcasts),
                  title: Text(tr('相似频道')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SimilarChannelsPage(session: _s, chatId: widget.chatId),
                    ),
                  ),
                ),
              // Boosts, for channels and groups that are supergroups.
              if (chat.o('type')?.type == 'chatTypeSupergroup' && App.settings.shows(Tidied.boosts))
                ListTile(
                  leading: const Icon(Icons.bolt_outlined),
                  title: Text(tr('助力')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => BoostPage(session: _s, chatId: widget.chatId),
                    ),
                  ),
                ),
              if (!private && (_full?.b('can_get_statistics') ?? false))
                ListTile(
                  leading: const Icon(Icons.insights_outlined),
                  title: Text(tr('统计数据')),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ChatStatisticsPage(session: _s, chatId: widget.chatId),
                    ),
                  ),
                ),
              if (!private && ChatRights.of(_s, chat).canInvite)
                ListTile(
                  leading: IconAvatar(icon: Icons.person_add_alt_1, color: scheme.primary, foreground: scheme.onPrimary),
                  title: Text(
                    isChannelChat(chat) ? tr('邀请订阅者') : tr('添加成员'),
                    style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w500),
                  ),
                  onTap: () => _addMembers(chat),
                ),
              if (_members.isNotEmpty) ...[
                Container(
                  width: double.infinity,
                  color: scheme.surfaceContainerLow,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  child: Text(isChannelChat(chat) ? tr('订阅者') : tr('成员'), style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
                ),
                for (final m in _members)
                  ListTile(
                    leading: SenderAvatar(session: _s, sender: m.o('member_id'), size: 40),
                    title: Text(senderName(_s, m.o('member_id')), maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: m.o('member_id')?.type == 'messageSenderUser' ? Text(userStatusText(_s.users.users[m.o('member_id')!.i('user_id')])) : null,
                    trailing: switch (m.o('status')?.type) {
                      'chatMemberStatusCreator' => Text(tr('群主'), style: TextStyle(color: scheme.primary, fontSize: 13)),
                      'chatMemberStatusAdministrator' => Text(tr('管理员'), style: TextStyle(color: scheme.primary, fontSize: 13)),
                      _ => null,
                    },
                    onTap: () async {
                      final changed = await showMemberActions(context, _s, chat, m, onOpenProfile: () => _openMember(m));
                      if (changed && mounted) _load();
                    },
                  ),
              ],
              const SizedBox(height: 32),
            ],
          );
        },
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, required this.onTap, this.color});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// Overrides the theme's primary colour for the icon and label.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Material(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(Radii.medium),
          child: InkWell(
            borderRadius: BorderRadius.circular(Radii.medium),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Column(
                children: [
                  Icon(icon, color: color ?? scheme.primary),
                  const SizedBox(height: 4),
                  Text(label, style: TextStyle(fontSize: 12, color: color ?? scheme.primary), maxLines: 1),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// All photos/videos and files of a chat, with multi-select batch download.
class SharedMediaPage extends StatefulWidget {
  const SharedMediaPage({super.key, required this.session, required this.chatId});

  final Session session;
  final int chatId;

  @override
  State<SharedMediaPage> createState() => _SharedMediaPageState();
}

class _MediaTab {
  _MediaTab(this.filter);
  final String filter;
  final List<Json> items = [];
  bool loading = false;
  bool done = false;
  int nextFrom = 0;
}

class _SharedMediaPageState extends State<SharedMediaPage> with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this);
  final _media = _MediaTab('searchMessagesFilterPhotoAndVideo');
  final _docs = _MediaTab('searchMessagesFilterDocument');
  final Set<int> _selected = {};
  bool _selecting = false;

  Session get _s => widget.session;

  _MediaTab get _current => _tabs.index == 0 ? _media : _docs;

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (_tabs.indexIsChanging) return;
      setState(() => _selected.clear());
      _loadMore(_current);
    });
    _loadMore(_media);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _loadMore(_MediaTab tab) async {
    if (tab.loading || tab.done) return;
    setState(() => tab.loading = true);
    try {
      final r = await _s.send('searchChatMessages', {
        'chat_id': widget.chatId,
        'query': '',
        'from_message_id': tab.nextFrom,
        'offset': 0,
        'limit': 60,
        'filter': {'@type': tab.filter},
      });
      final batch = r.l('messages');
      // Nothing not to be shown in iOS apps.
      tab.items.addAll(batch.where((m) => messageRestriction(_s, m) == null));
      tab.nextFrom = r.i('next_from_message_id');
      if (batch.isEmpty || tab.nextFrom == 0) tab.done = true;
    } catch (_) {
      tab.done = true;
    } finally {
      if (mounted) setState(() => tab.loading = false);
    }
  }

  /// The downloadable file of a media/document message and whether it is a video.
  (Json?, bool) _fileOf(Json m) {
    final c = m.o('content') ?? const <String, dynamic>{};
    return switch (c.type) {
      'messagePhoto' => (pickPhotoSize(c.o('photo'), target: 100000)?.o('photo'), false),
      'messageVideo' => (c.o('video')?.o('video'), true),
      'messageDocument' => (c.o('document')?.o('document'), false),
      _ => (null, false),
    };
  }

  void _toggle(int id) => setState(() => _selected.contains(id) ? _selected.remove(id) : _selected.add(id));

  Future<void> _batchSave() async {
    final tab = _current;
    final targets = tab.items.where((m) => _selected.contains(m.i('id'))).toList();
    if (targets.isEmpty) return;
    final toGallery = tab == _media;
    final progress = ValueNotifier<int>(0);
    var cancelled = false;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        content: ValueListenableBuilder<int>(
          valueListenable: progress,
          builder: (context, done, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(value: done / targets.length),
              const SizedBox(height: 16),
              Text(tr('正在下载 {done} / {n}', {'done': done, 'n': targets.length})),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              cancelled = true;
              Navigator.pop(context);
            },
            child: Text(tr('取消')),
          ),
        ],
      ),
    );

    final paths = <String>[];
    var failed = 0;
    // Why the first one that failed did, to say so.
    String? reason;
    try {
      if (toGallery && !await Gal.hasPermission()) await Gal.requestPermission();
      for (final m in targets) {
        if (cancelled) break;
        final (file, isVideo) = _fileOf(m);
        final path = file == null ? null : await _s.files.downloadAndWait(file);
        if (path == null) {
          failed++;
          reason ??= file == null ? tr('这类消息没有可保存的文件') : tr('文件没能下载下来，请检查网络');
        } else if (toGallery) {
          try {
            isVideo ? await Gal.putVideo(path) : await Gal.putImage(path);
          } catch (e) {
            failed++;
            reason ??= describeError(e);
          }
        } else {
          paths.add(path);
        }
        progress.value++;
      }
    } finally {
      if (!cancelled && mounted) Navigator.of(context, rootNavigator: true).pop();
    }
    if (!mounted || cancelled) return;
    if (toGallery) {
      showSnack(
        context,
        failed == 0
            ? tr('已保存 {n} 项到相册', {'n': targets.length})
            : tr('已保存 {v} 项，{failed} 项失败：{reason}', {'v': targets.length - failed, 'failed': failed, 'reason': reason}),
      );
    } else if (paths.isNotEmpty) {
      await SharePlus.instance.share(
        ShareParams(
          files: [for (final p in paths) XFile(p)],
          sharePositionOrigin: Rect.fromLTWH(0, MediaQuery.sizeOf(context).height - 80, MediaQuery.sizeOf(context).width, 80),
        ),
      );
    }
    setState(() {
      _selected.clear();
      _selecting = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: FloatingAppBar(
        title: Text(_selecting ? tr('已选择 {n} 项', {'n': _selected.length}) : tr('媒体与文件')),
        actions: [
          if (_selecting)
            TextButton(
              onPressed: () => setState(() {
                final all = _current.items.map((m) => m.i('id')).toSet();
                _selected.length == all.length ? _selected.clear() : _selected.addAll(all);
              }),
              child: Text(tr('全选')),
            ),
          TextButton(
            onPressed: () => setState(() {
              _selecting = !_selecting;
              _selected.clear();
            }),
            child: Text(_selecting ? tr('取消') : tr('选择')),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: [
            Tab(text: tr('图片和视频')),
            Tab(text: tr('文件')),
          ],
        ),
      ),
      bottomNavigationBar: _selecting
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: FilledButton.icon(
                  onPressed: _selected.isEmpty ? null : _batchSave,
                  icon: const Icon(Icons.download),
                  label: Text(_tabs.index == 0 ? tr('保存 {n} 项到相册', {'n': _selected.length}) : tr('下载并导出 {n} 个文件', {'n': _selected.length})),
                ),
              ),
            )
          : null,
      body: TabBarView(controller: _tabs, children: [_grid(scheme), _list(scheme)]),
    );
  }

  Widget _empty(_MediaTab tab, String what) => tab.loading
      ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
      : CenteredMessage(icon: Icons.perm_media_outlined, title: tr('这个对话里还没有{what}', {'what': what}));

  bool _onScroll(ScrollNotification n, _MediaTab tab) {
    if (n.metrics.extentAfter < 500) _loadMore(tab);
    return false;
  }

  Widget _grid(ColorScheme scheme) {
    if (_media.items.isEmpty) return _empty(_media, tr('图片或视频'));
    return NotificationListener<ScrollNotification>(
      onNotification: (n) => _onScroll(n, _media),
      child: GridView.builder(
        padding: const EdgeInsets.all(2),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 2, crossAxisSpacing: 2),
        itemCount: _media.items.length,
        itemBuilder: (context, i) {
          final m = _media.items[i];
          final c = m.o('content')!;
          final isVideo = c.type == 'messageVideo';
          final photo = c.o('photo');
          final video = c.o('video');
          final selected = _selected.contains(m.i('id'));
          return GestureDetector(
            onLongPress: () => setState(() {
              _selecting = true;
              _selected.add(m.i('id'));
            }),
            onTap: () {
              if (_selecting) {
                _toggle(m.i('id'));
              } else {
                openChatMedia(context, _s, m);
              }
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                SensitiveCover(
                  session: _s,
                  message: m,
                  small: true,
                  child: TdImage(
                    session: _s,
                    file: isVideo ? video?.o('thumbnail')?.o('file') : pickPhotoSize(photo, target: 300)?.o('photo'),
                    minithumbnail: (isVideo ? video : photo)?.o('minithumbnail'),
                    priority: 2,
                    cacheWidth: 400,
                  ),
                ),
                if (isVideo)
                  Positioned(
                    left: 4,
                    bottom: 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(Radii.small)),
                      child: Text('▶ ${formatDuration(video?.i('duration') ?? 0)}', style: const TextStyle(color: Colors.white, fontSize: 11)),
                    ),
                  ),
                if (_selecting)
                  Positioned(
                    right: 5,
                    top: 5,
                    child: Icon(
                      selected ? Icons.check_circle : Icons.radio_button_unchecked,
                      color: selected ? scheme.primary : Colors.white,
                      shadows: const [Shadow(blurRadius: 3)],
                    ),
                  ),
                if (selected)
                  Positioned.fill(
                    child: IgnorePointer(child: ColoredBox(color: scheme.primary.withValues(alpha: 0.25))),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _list(ColorScheme scheme) {
    if (_docs.items.isEmpty) return _empty(_docs, tr('文件'));
    return NotificationListener<ScrollNotification>(
      onNotification: (n) => _onScroll(n, _docs),
      child: ListView.builder(
        itemCount: _docs.items.length,
        itemBuilder: (context, i) {
          final m = _docs.items[i];
          final d = m.o('content')?.o('document');
          final file = d?.o('document');
          final selected = _selected.contains(m.i('id'));
          return TdFileBuilder(
            session: _s,
            file: file,
            autoDownload: false,
            builder: (context, path, progress, downloading) => ListTile(
              leading: _selecting
                  ? Icon(selected ? Icons.check_circle : Icons.radio_button_unchecked, color: selected ? scheme.primary : scheme.outline)
                  : CircleAvatar(child: Icon(path != null ? Icons.insert_drive_file : (downloading ? Icons.downloading : Icons.arrow_downward))),
              title: Text(d?.s('file_name') ?? tr('文件'), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                [
                  formatBytes(file?.i('size') ?? 0),
                  formatListDate(m.i('date')),
                  if (downloading) '${(progress * 100).round()}%${_s.files.limitedMark()}',
                ].join(' · '),
              ),
              onLongPress: () => setState(() {
                _selecting = true;
                _selected.add(m.i('id'));
              }),
              onTap: () {
                if (_selecting) {
                  _toggle(m.i('id'));
                } else if (path != null) {
                  shareFile(context, path);
                } else if (file != null) {
                  _s.files.download(file, priority: 20);
                }
              },
            ),
          );
        },
      ),
    );
  }
}
