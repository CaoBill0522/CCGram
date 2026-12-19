import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/app_version.dart';
import '../../core/auto_download.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/settings.dart';
import '../../td/td_client.dart';
import '../../td/td_json.dart';
import '../chat/sticker_sets.dart';
import '../home/chat_list.dart';
import '../home/folder_pages.dart';
import '../widgets/glass.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';
import 'account_page.dart';
import 'business_page.dart';
import 'ccgram_features_page.dart';
import 'language_page.dart';
import 'my_qr_page.dart';
import 'notifications_page.dart';
import 'privacy_page.dart';
import 'proxy_page.dart';
import '../../l10n/l10n.dart';
import '../widgets/design.dart';

/// The Me tab, as in WeChat: the profile, 我的二维码, then 收藏 (Saved Messages),
/// 表情 (stickers) and CCGram 特性 (all CCGram adds, how the app looks
/// included) together, then 设置 (Telegram's own settings).
class MePage extends StatelessWidget {
  const MePage({super.key, required this.session});

  final Session session;

  void _push(BuildContext context, Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  /// Telegram's Saved Messages: the chat with oneself.
  Future<void> _openSaved(BuildContext context) async {
    try {
      final chat = await session.send('createPrivateChat', {'user_id': session.users.myId, 'force': false});
      if (context.mounted) openChat(context, session, chat.i('id'));
    } catch (e) {
      if (context.mounted) showSnack(context, tr('打不开收藏：{describeError}', {'describeError': describeError(e)}));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: groupedBackground(scheme),
      // No header: the profile is what the page starts with, as in WeChat.
      body: StatusBarGlass(
        child: ListenableBuilder(
          listenable: session.users.me,
          builder: (context, _) {
            final me = session.users.myUser;
            final username = usernameOf(me);
            final insets = MediaQuery.paddingOf(context);
            return ListView(
              // The profile reaches up behind the status bar, so pulling past it would
              // only show a gap above it.
              physics: const TopClampedScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
              // The end stays clear of the tab bar.
              padding: EdgeInsets.only(bottom: insets.bottom),
              children: [
                // The one way into the account's own profile (photo, name, bio, username,
                // phone number, two-step verification).
                Material(
                  color: groupedCard(scheme),
                  child: InkWell(
                    onTap: () => _push(context, AccountPage(session: session)),
                    child: Padding(
                      // WeChat's proportions: the photo well below the status bar, as much room again under it.
                      // The right edge as the rows under it have theirs, so the chevrons line up.
                      padding: EdgeInsets.fromLTRB(28, insets.top + 56, 10, 59),
                      child: Row(
                        children: [
                          UserAvatar(session: session, userId: session.users.myId, size: 64),
                          const SizedBox(width: 21),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  userDisplayName(me),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
                                ),
                                // As WeChat shows its ID: the username, the handle people find you by.
                                // No phone number here: it is on the account page behind this.
                                const SizedBox(height: 10),
                                Text(
                                  'Telegram ID: ${username ?? tr('未设置')}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 16, color: scheme.onSurfaceVariant),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right, size: 22, color: scheme.outline),
                        ],
                      ),
                    ),
                  ),
                ),
                // As in WeChat: blocks across the whole width, a narrow strip of the page
                // between them, no rounded cards.
                const _Gap(),
                _Block(
                  children: [
                    _MeRow(
                      icon: Icons.qr_code_2,
                      color: TileColors.green,
                      title: tr('我的二维码'),
                      onTap: () => _push(context, MyQrPage(session: session)),
                    ),
                  ],
                ),
                const _Gap(),
                _Block(
                  children: [
                    _MeRow(icon: Icons.bookmark_outline, color: TileColors.indigo, title: tr('收藏'), onTap: () => _openSaved(context)),
                    _MeRow(
                      icon: Icons.emoji_emotions_outlined,
                      color: TileColors.orange,
                      title: tr('表情'),
                      onTap: () => _push(context, StickerSearchPage(session: session)),
                    ),
                    _MeRow(
                      leading: const CCGramLogo(size: _MeRow.tile),
                      title: tr('CCGram 特性'),
                      onTap: () => _push(context, CCGramFeaturesPage(session: session)),
                    ),
                  ],
                ),
                const _Gap(),
                _Block(
                  children: [
                    _MeRow(
                      icon: Icons.settings_outlined,
                      color: TileColors.blue,
                      title: tr('设置'),
                      onTap: () => _push(context, SettingsPage(session: session)),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The strip of page between two blocks of the Me tab.
class _Gap extends StatelessWidget {
  const _Gap();

  @override
  Widget build(BuildContext context) => const SizedBox(height: 8);
}

/// Rows of the Me tab across the whole width, a line under the text between them.
class _Block extends StatelessWidget {
  const _Block({required this.children});

  final List<_MeRow> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: groupedCard(scheme),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, row) in children.indexed) ...[
            if (i > 0) Divider(height: 0.5, thickness: 0.5, indent: _MeRow.text, color: scheme.outlineVariant.withValues(alpha: 0.6)),
            row,
          ],
        ],
      ),
    );
  }
}

/// A row of the Me tab, in WeChat's proportions: 56 tall, the icon near the
/// edge, the title from 56 in, a little larger than in settings.
class _MeRow extends StatelessWidget {
  const _MeRow({this.icon, this.color = TileColors.blue, this.leading, required this.title, required this.onTap});

  /// The icon tile's size.
  static const tile = 28.0;

  /// Where the title starts, and the lines between rows.
  static const text = 56.0;
  static const _edge = 16.0;

  final IconData? icon;
  final Color color;

  /// In place of the icon tile.
  final Widget? leading;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(_edge, 8, 10, 8),
          child: Row(
            children: [
              SizedBox.square(
                dimension: tile,
                child:
                    leading ??
                    DecoratedBox(
                      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(Radii.small)),
                      child: Icon(icon, size: 18, color: Colors.white),
                    ),
              ),
              const SizedBox(width: text - _edge - tile),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 17, color: scheme.onSurface),
                ),
              ),
              Icon(Icons.chevron_right, size: 22, color: scheme.outline),
            ],
          ),
        ),
      ),
    );
  }
}

/// Everything that is set rather than used, behind 设置 on the Me tab.
///
/// How the settings pages are laid out (CCGram 特性 too):
/// - 设置 keeps Telegram's own settings; everything CCGram adds (how the app looks,
///   keywords, AI, account tools) is in CCGram 特性, sorted by what it is for.
/// - Order goes from what matters most to what is needed least: the account and
///   its safety, privacy; then how messages reach you (通知, 语言); then the
///   phone's storage and the connection; switching account and signing out last.
/// - A page that only leads to other pages shows each as a row with a coloured
///   icon, its current state on the right and an arrow.
/// - A page of settings shows rows without icons: a name, and on the right its
///   value or switch. What a setting does is said under its group, not in the row.
/// - Anything that can't be undone (退出, 删除, 关闭) is a red row of its own at
///   the end of its page.
/// - Every setting is in one place only.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.session});

  final Session session;

  void _push(BuildContext context, Widget page) => Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    return GroupedScaffold(
      title: Text(tr('设置')),
      body: ListenableBuilder(
        listenable: Listenable.merge([App.accounts, App.ai]),
        builder: (context, _) => ListView(
          children: [
            SettingsGroup(
              children: [
                SettingsRow(
                  icon: Icons.verified_user_outlined,
                  iconColor: TileColors.green,
                  title: tr('账号与安全'),
                  onTap: () => _push(context, AccountSecurityPage(session: session)),
                ),
                SettingsRow(
                  icon: Icons.lock_outline,
                  iconColor: TileColors.indigo,
                  title: tr('隐私'),
                  onTap: () => _push(context, PrivacyPage(session: session)),
                ),
              ],
            ),
            SettingsGroup(
              // Where what used to be here (外观, 聊天, AI) went.
              children: [
                SettingsRow(
                  icon: Icons.notifications_outlined,
                  iconColor: TileColors.red,
                  title: tr('通知'),
                  value: switchState(App.settings.notificationsEnabled),
                  onTap: () => _push(context, NotificationsPage(session: session)),
                ),
                SettingsRow(
                  icon: Icons.folder_outlined,
                  iconColor: TileColors.blue,
                  title: tr('聊天文件夹'),
                  onTap: () => _push(context, ChatFoldersPage(session: session)),
                ),
                // With the folders: both are about how chats are handled. Can be
                // put out of sight (CCGram 净化).
                if (App.settings.shows(Tidied.business))
                  SettingsRow(
                    icon: Icons.storefront_outlined,
                    iconColor: TileColors.orange,
                    title: tr('Telegram Business'),
                    onTap: () => _push(context, BusinessPage(session: session)),
                  ),
                SettingsRow(
                  icon: Icons.language,
                  iconColor: TileColors.blue,
                  title: tr('语言'),
                  value: Text(languageSummary()),
                  onTap: () => _push(context, const LanguagePage()),
                ),
              ],
            ),
            SettingsGroup(
              children: [
                SettingsRow(
                  icon: Icons.storage_outlined,
                  iconColor: TileColors.gray,
                  title: tr('存储空间'),
                  onTap: () => _push(context, StoragePage(session: session)),
                ),
                SettingsRow(
                  icon: Icons.vpn_lock_outlined,
                  iconColor: TileColors.blue,
                  title: tr('代理'),
                  onTap: () => _push(context, ProxyPage(session: session)),
                ),
              ],
            ),
            SettingsGroup(
              children: [
                SettingsRow(
                  icon: Icons.switch_account_outlined,
                  iconColor: TileColors.teal,
                  title: tr('切换账号'),
                  value: App.accounts.sessions.length > 1 ? Text(tr('{n} 个账号', {'n': App.accounts.sessions.length})) : null,
                  onTap: () => _push(context, const AccountsPage()),
                ),
              ],
            ),
            SettingsGroup(
              children: [
                SettingsRow(
                  title: tr('退出登录'),
                  centered: true,
                  destructive: true,
                  onTap: () async {
                    if (!await confirm(context, tr('退出当前账号？'), message: tr('本机上这个账号的聊天缓存会被清除，之前导出的登录备份也会失效。'), ok: tr('退出'), destructive: true)) return;
                    App.popToRoot();
                    App.accounts.logOut(session.slot);
                  },
                ),
              ],
            ),
            _About(session: session),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }
}

/// The accounts on this device: tap one to switch to it, or add another. Also
/// reached by holding 我 in the tab bar.
class AccountsPage extends StatelessWidget {
  const AccountsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GroupedScaffold(
      title: Text(tr('切换账号')),
      body: ListenableBuilder(
        listenable: App.accounts,
        builder: (context, _) {
          final accounts = App.accounts;
          return ListView(
            children: [
              SettingsGroup(
                dividerIndent: 58,
                children: [
                  for (final e in accounts.sessions.entries)
                    ListenableBuilder(
                      listenable: Listenable.merge([e.value.users.me, e.value.auth]),
                      builder: (context, _) {
                        final s = e.value;
                        final me = s.auth.isReady ? s.users.myUser : null;
                        final current = e.key == accounts.activeSlot;
                        return SettingsRow(
                          leading: me == null ? const IconAvatar(icon: Icons.person_outline, size: 30) : UserAvatar(session: s, userId: s.users.myId, size: 30),
                          title: me == null ? (s.auth.kind == 'loading' ? tr('正在加载…') : tr('未完成登录的账号')) : userDisplayName(me),
                          trailing: current ? Icon(Icons.check, color: scheme.primary) : null,
                          onTap: current
                              ? null
                              : () {
                                  App.popToRoot();
                                  accounts.switchTo(e.key);
                                },
                        );
                      },
                    ),
                ],
              ),
              SettingsGroup(
                children: [
                  SettingsRow(
                    icon: Icons.person_add_alt,
                    iconColor: TileColors.blue,
                    title: tr('添加账号'),
                    onTap: () {
                      App.popToRoot();
                      accounts.addAccount();
                    },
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

class _About extends StatefulWidget {
  const _About({required this.session});

  final Session session;

  @override
  State<_About> createState() => _AboutState();
}

class _AboutState extends State<_About> {
  String _td = '';

  @override
  void initState() {
    super.initState();
    TdLib.instance().then((lib) {
      final v = lib.execute({'@type': 'getOption', 'name': 'version'});
      if (mounted) setState(() => _td = v?.s('value') ?? '');
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Text(
        tr('CCGram {ver}{v}{v2}\n使用 Telegram API 的第三方客户端，不是 Telegram 官方应用', {
          'ver': appVersion,
          'v': _td.isEmpty ? '' : ' · TDLib $_td',
          'v2': App.settings.useTestDc ? tr(' · 测试服务器') : '',
        }),
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}

// ---------------------------------------------------------------------------

class StoragePage extends StatefulWidget {
  const StoragePage({super.key, required this.session});

  final Session session;

  @override
  State<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<StoragePage> {
  Json? _stats;
  bool _cleaning = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await widget.session.send('getStorageStatisticsFast');
      if (mounted) setState(() => _stats = r);
    } catch (_) {}
  }

  Future<void> _clean() async {
    if (!await confirm(context, tr('清理媒体缓存？'), message: tr('已下载的图片、视频和文件会被删除，需要时会重新下载。聊天记录不受影响。'), ok: tr('清理'))) return;
    setState(() => _cleaning = true);
    try {
      await widget.session.send('optimizeStorage', {
        'size': 0,
        'ttl': 0,
        'count': 0,
        'immunity_delay': 0,
        'return_deleted_file_statistics': false,
        'chat_limit': 0,
      });
      if (mounted) showSnack(context, tr('清理完成'));
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
    if (mounted) setState(() => _cleaning = false);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final st = _stats;
    return GroupedScaffold(
      title: Text(tr('存储空间')),
      body: st == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : ListView(
              children: [
                SettingsGroup(
                  dividerIndent: 16,
                  children: [
                    SettingsRow(
                      title: tr('媒体和文件缓存'),
                      subtitle: Text(tr('{fileCount} 个文件', {'fileCount': st.i('file_count')})),
                      value: Text(formatBytes(st.i('files_size'))),
                    ),
                    SettingsRow(title: tr('聊天数据库'), value: Text(formatBytes(st.i('database_size')))),
                  ],
                ),
                SettingsGroup(
                  children: [SettingsRow(title: _cleaning ? tr('正在清理…') : tr('清理媒体缓存'), centered: true, onTap: _cleaning ? null : _clean)],
                ),
                ListenableBuilder(
                  listenable: AutoDownload.instance,
                  builder: (context, _) => SettingsGroup(
                    title: tr('自动下载'),
                    children: [
                      for (final mobile in [true, false])
                        SettingsRow(
                          title: mobile ? tr('使用移动数据时') : tr('使用 Wi-Fi 时'),
                          value: Text(autoDownloadSummary(AutoDownload.instance.rulesFor(mobile: mobile))),
                          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => AutoDownloadPage(mobile: mobile))),
                        ),
                    ],
                  ),
                ),
                SettingsGroup(
                  children: [
                    SettingsRow(
                      title: tr('网络用量'),
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => NetworkUsagePage(session: widget.session))),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

/// How much CCGram has sent and received, over mobile data and Wi-Fi, by kind.
class NetworkUsagePage extends StatefulWidget {
  const NetworkUsagePage({super.key, required this.session});

  final Session session;

  @override
  State<NetworkUsagePage> createState() => _NetworkUsagePageState();
}

class _NetworkUsagePageState extends State<NetworkUsagePage> {
  Json? _stats;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await widget.session.send('getNetworkStatistics', {'only_current': false});
      if (mounted) setState(() => _stats = r);
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _reset() async {
    if (!await confirm(context, tr('把网络用量清零？'), ok: tr('清零'))) return;
    try {
      await widget.session.send('resetNetworkStatistics');
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  static String _kind(Json entry) {
    if (entry.type == 'networkStatisticsEntryCall') return tr('通话');
    return switch (entry.o('file_type')?.type) {
      'fileTypeNone' || null => tr('消息和其他'),
      'fileTypePhoto' || 'fileTypeProfilePhoto' || 'fileTypeThumbnail' || 'fileTypeWallpaper' => tr('图片'),
      'fileTypeVideo' || 'fileTypeVideoNote' || 'fileTypeAnimation' || 'fileTypeVideoStory' => tr('视频'),
      'fileTypeVoiceNote' || 'fileTypeAudio' => tr('语音和音乐'),
      'fileTypeSticker' => tr('贴纸'),
      'fileTypeDocument' => tr('文件'),
      _ => tr('消息和其他'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final st = _stats;
    // By network, then by kind: (sent, received).
    final totals = <String, Map<String, (int, int)>>{};
    for (final e in st?.l('entries') ?? const <Json>[]) {
      if (e.i('sent_bytes') + e.i('received_bytes') == 0) continue;
      final network = switch (e.o('network_type')?.type) {
        'networkTypeMobile' || 'networkTypeMobileRoaming' => tr('移动数据'),
        'networkTypeWiFi' => tr('Wi-Fi'),
        _ => tr('其他网络'),
      };
      final kinds = totals.putIfAbsent(network, () => {});
      final (sent, received) = kinds[_kind(e)] ?? (0, 0);
      kinds[_kind(e)] = (sent + e.i('sent_bytes'), received + e.i('received_bytes'));
    }
    final since = st?.i('since_date') ?? 0;
    return GroupedScaffold(
      title: Text(tr('网络用量')),
      body: st == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : ListView(
              children: [
                for (final network in totals.keys)
                  SettingsGroup(
                    title: network,
                    dividerIndent: 16,
                    children: [
                      for (final MapEntry(key: kind, value: (sent, received)) in totals[network]!.entries)
                        if (sent + received > 0)
                          SettingsRow(title: kind, value: Text(tr('↑ {sent}  ↓ {received}', {'sent': formatBytes(sent), 'received': formatBytes(received)}))),
                    ],
                  ),
                if (totals.isEmpty) CenteredMessage(icon: Icons.data_usage, title: tr('还没有网络用量')),
                SettingsGroup(
                  footer: since == 0 ? null : tr('从 {date} 开始统计。', {'date': formatFullDate(since)}),
                  children: [SettingsRow(title: tr('清零'), centered: true, destructive: true, onTap: _reset)],
                ),
              ],
            ),
    );
  }
}

/// What the rules let download by themselves, in a few words.
String autoDownloadSummary(AutoDownloadRules r) {
  final parts = [if (r.photos) tr('图片'), if (r.gifs) tr('GIF'), if (r.videoMb > 0) tr('视频'), if (r.fileMb > 0) tr('文件')];
  return parts.isEmpty ? tr('都不自动下载') : listJoin(parts);
}

/// What downloads by itself on mobile data, or on Wi-Fi.
class AutoDownloadPage extends StatelessWidget {
  const AutoDownloadPage({super.key, required this.mobile});

  final bool mobile;

  static const _videoSizes = [0, 10, 50, 2000];
  static const _fileSizes = [0, 1, 10, 100];

  static String _sizeLabel(int mb) => switch (mb) {
    0 => tr('不自动下载'),
    2000 => tr('不限大小'),
    _ => tr('{n} MB 以内', {'n': mb}),
  };

  @override
  Widget build(BuildContext context) {
    final a = AutoDownload.instance;
    return GroupedScaffold(
      title: Text(mobile ? tr('使用移动数据时') : tr('使用 Wi-Fi 时')),
      body: ListenableBuilder(
        listenable: a,
        builder: (context, _) {
          final r = a.rulesFor(mobile: mobile);
          void set(AutoDownloadRules next) => a.setRules(mobile: mobile, rules: next);
          Future<void> pick(String title, List<int> sizes, int current, void Function(int) apply) async {
            final mb = await showModalBottomSheet<int>(
              context: context,
              showDragHandle: true,
              builder: (context) => SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(title)),
                    for (final s in sizes)
                      ListTile(
                        title: Text(_sizeLabel(s)),
                        trailing: s == current ? Icon(Icons.check, color: Theme.of(context).colorScheme.primary) : null,
                        onTap: () => Navigator.pop(context, s),
                      ),
                  ],
                ),
              ),
            );
            if (mb != null) apply(mb);
          }

          return ListView(
            children: [
              SettingsGroup(
                children: [
                  SettingsRow(
                    title: tr('图片'),
                    trailing: Switch.adaptive(
                      value: r.photos,
                      onChanged: (v) => set(r.copyWith(photos: v)),
                    ),
                    onTap: () => set(r.copyWith(photos: !r.photos)),
                  ),
                  SettingsRow(
                    title: tr('GIF 和视频消息'),
                    trailing: Switch.adaptive(
                      value: r.gifs,
                      onChanged: (v) => set(r.copyWith(gifs: v)),
                    ),
                    onTap: () => set(r.copyWith(gifs: !r.gifs)),
                  ),
                  SettingsRow(
                    title: tr('视频'),
                    value: Text(_sizeLabel(r.videoMb)),
                    onTap: () => pick(tr('多大的视频自动下载'), _videoSizes, r.videoMb, (mb) => set(r.copyWith(videoMb: mb))),
                  ),
                  SettingsRow(
                    title: tr('文件'),
                    value: Text(_sizeLabel(r.fileMb)),
                    onTap: () => pick(tr('多大的文件自动下载'), _fileSizes, r.fileMb, (mb) => set(r.copyWith(fileMb: mb))),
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
