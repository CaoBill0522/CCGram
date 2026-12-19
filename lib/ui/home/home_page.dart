import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app.dart';
import '../../core/format.dart';
import '../../core/notifications.dart';
import '../../core/session.dart';
import '../../core/settings.dart';
import '../../core/stores.dart';
import '../../td/td_json.dart';
import '../settings/settings_page.dart';
import '../widgets/design.dart';
import '../widgets/glass.dart';
import '../widgets/motion.dart';
import '../widgets/td_widgets.dart';
import 'chat_list.dart';
import 'contacts_page.dart';
import 'feed_page.dart';
import 'folder_pages.dart';
import '../stories/stories_bar.dart';
import '../../l10n/l10n.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.session});

  final Session session;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  int _tab = 0;

  /// Chats with unread messages, for the badge on the first tab. The main list
  /// changes with every message; the tab bar only redraws when this number does.
  final _unread = ValueNotifier<int>(0);
  late final Listenable _mainList = widget.session.chats.listListenable(const ChatListKey.main());

  void _countUnread() => _unread.value = widget.session.chats.unreadChats(const ChatListKey.main(), includeMuted: App.settings.badgeIncludesMuted);

  @override
  void initState() {
    super.initState();
    _mainList.addListener(_countUnread);
    App.settings.addListener(_countUnread);
    _countUnread();
    if (App.settings.notificationsEnabled) NotificationService.instance.requestPermission();
    WidgetsBinding.instance.addObserver(this);
    _setOnline(true);
    // Archived chats only become known once their list has been asked for.
    widget.session.chats.loadMore(const ChatListKey.archive());
    // The other accounts' names and photos, ready for holding 我.
    for (final other in App.accounts.sessions.values) {
      if (other != widget.session && other.auth.isReady) other.users.ensureMe();
    }
    widget.session.files.speedLimited.addListener(_onSpeedLimited);
  }

  /// When each kind was last explained, so a long download does not repeat it.
  final Map<bool, DateTime> _speedNoticeAt = {};

  /// Telegram is slowing this account's downloads or uploads (no Premium): says
  /// why, at most every ten minutes for each.
  void _onSpeedLimited() {
    final files = widget.session.files;
    final upload = files.speedLimited.value;
    if (upload == null || !mounted) return;
    final last = _speedNoticeAt[upload];
    if (last != null && DateTime.now().difference(last) < const Duration(minutes: 10)) return;
    _speedNoticeAt[upload] = DateTime.now();
    showSnack(context, speedLimitNotice(upload: upload, speedup: upload ? files.uploadSpeedup : files.downloadSpeedup));
  }

  @override
  void dispose() {
    widget.session.files.speedLimited.removeListener(_onSpeedLimited);
    _mainList.removeListener(_countUnread);
    App.settings.removeListener(_countUnread);
    _unread.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _setOnline(false);
    super.dispose();
  }

  /// Tells Telegram whether the user is looking at the app, which is what makes them
  /// show as "online" to others and lets the server time read receipts properly.
  void _setOnline(bool online) {
    widget.session.post('setOption', {
      'name': 'online',
      'value': {'@type': 'optionValueBoolean', 'value': online},
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _setOnline(state == AppLifecycleState.resumed);

  /// Asks the chat list for the next unread chat.
  final _jumper = ChatListJumper();

  /// The other accounts on this device, to switch to by holding 我, then adding
  /// one: the only ways to either, now that 设置 has neither.
  List<TabAction> _accountActions() => [
    for (final e in App.accounts.sessions.entries)
      if (e.value != widget.session)
        TabAction(
          leading: _accountAvatar(e.value),
          label: _accountName(e.value),
          onTap: () {
            App.popToRoot();
            App.accounts.switchTo(e.key);
          },
        ),
    TabAction(
      icon: Icons.person_add_alt,
      label: tr('添加账号'),
      onTap: () {
        App.popToRoot();
        App.accounts.addAccount();
      },
    ),
  ];

  static String _accountName(Session s) {
    if (!s.auth.isReady) return s.auth.kind == 'loading' ? tr('正在加载…') : tr('未完成登录的账号');
    final me = s.users.myUser;
    return me == null ? tr('正在加载…') : userDisplayName(me);
  }

  static Widget _accountAvatar(Session s) => s.auth.isReady && s.users.myUser != null
      ? UserAvatar(session: s, userId: s.users.myId, size: 28)
      : const IconAvatar(icon: Icons.person_outline, size: 28);

  /// Brings the next unread chat to the top of the chat list, switching to it first.
  Future<void> _locateUnread() async {
    if (_tab != 0) {
      setState(() => _tab = 0);
      await WidgetsBinding.instance.endOfFrame;
    }
    final found = await _jumper.nextUnread();
    if (!found && mounted) showSnack(context, tr('没有未读消息'));
  }

  Future<void> _readAll() async {
    try {
      final count = await markAllRead(widget.session);
      if (!mounted) return;
      if (count == 0) {
        showSnack(context, tr('没有未读消息'));
      } else {
        showSnack(context, widget.session.addon?.readAllNote(count) ?? tr('已把 {count} 个对话标为已读', {'count': count}));
      }
    } catch (e) {
      if (mounted) showSnack(context, tr('没能全部标为已读：{describeError}', {'describeError': describeError(e)}));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    return ListenableBuilder(
      listenable: App.settings,
      builder: (context, _) {
        final settings = App.settings;
        // 通讯录 and 发现 can be left out of the tab bar (个性化 (CCGram 特性)); a page left out
        // while it was open gives way to the chats.
        final pages = [0, if (settings.contactsTab) 1, if (settings.discoverTab) 2, 3];
        final tab = pages.contains(_tab) ? _tab : 0;
        return Scaffold(
          // The pages run on under the floating tab bar; their lists end above it.
          extendBody: true,
          body: FadeThroughStack(
            index: tab,
            children: [
              ChatsTab(session: s, jumper: _jumper),
              ContactsPage(session: s),
              FeedPage(session: s, active: tab == 2),
              MePage(session: s),
            ],
          ),
          bottomNavigationBar: ValueListenableBuilder<int>(
            valueListenable: _unread,
            builder: (context, unread, _) {
              final all = [
                FloatingTab(
                  icon: Icons.chat_bubble_outline,
                  selectedIcon: Icons.chat_bubble,
                  label: tr('消息@@tab'),
                  badge: unread,
                  actions: () => [
                    TabAction(icon: Icons.mark_chat_unread_outlined, label: tr('定位未读消息'), onTap: _locateUnread),
                    TabAction(icon: Icons.done_all, label: tr('全部已读'), onTap: _readAll),
                  ],
                ),
                FloatingTab(icon: Icons.people_outline, selectedIcon: Icons.people, label: tr('通讯录')),
                FloatingTab(icon: Icons.explore_outlined, selectedIcon: Icons.explore, label: tr('发现')),
                FloatingTab(icon: Icons.person_outline, selectedIcon: Icons.person, label: tr('我'), actions: _accountActions),
              ];
              return FloatingTabBar(
                selected: pages.indexOf(tab),
                onSelected: (i) => setState(() => _tab = pages[i]),
                onSearch: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SearchPage(session: s))),
                labels: settings.tabLabels,
                tabs: [for (final p in pages) all[p]],
              );
            },
          ),
        );
      },
    );
  }
}

/// Chat list with folder tabs and quick filters.
class ChatsTab extends StatefulWidget {
  const ChatsTab({super.key, required this.session, this.jumper});

  final Session session;
  final ChatListJumper? jumper;

  @override
  State<ChatsTab> createState() => _ChatsTabState();
}

class _ChatsTabState extends State<ChatsTab> {
  ChatListKey _list = const ChatListKey.main();
  final Set<QuickFilter> _filters = {};
  bool _showFilters = false;

  /// Whether the folder chosen last is to the right of the one before it.
  bool _forward = true;

  Session get _s => widget.session;

  static const _folderRow = 46.0;
  static const _filterRow = 44.0;

  /// The stories can be put out of sight for good (CCGram 净化).
  bool _stories = App.settings.shows(Tidied.stories);

  @override
  void initState() {
    super.initState();
    App.settings.addListener(_onSettings);
    _s.chats.foldersPulse.addListener(_onFolders);
  }

  @override
  void dispose() {
    App.settings.removeListener(_onSettings);
    _s.chats.foldersPulse.removeListener(_onFolders);
    super.dispose();
  }

  @override
  void didUpdateWidget(ChatsTab old) {
    super.didUpdateWidget(old);
    if (old.session == widget.session) return;
    old.session.chats.foldersPulse.removeListener(_onFolders);
    widget.session.chats.foldersPulse.addListener(_onFolders);
  }

  /// The folder on show was deleted (here or on another device): back to all chats.
  void _onFolders() {
    if (_list.kind != 'chatListFolder' || _s.chats.folders.any((f) => f.i('id') == _list.folderId)) return;
    setState(() {
      _list = const ChatListKey.main();
      _forward = false;
    });
  }

  void _onSettings() {
    final stories = App.settings.shows(Tidied.stories);
    if (stories != _stories) setState(() => _stories = stories);
  }

  @override
  Widget build(BuildContext context) {
    // Built once and handed through, so the header growing does not rebuild it.
    final list = SlideSwitcher(
      forward: _forward,
      child: ChatListView(
        key: ValueKey(_list),
        session: _s,
        listKey: _list,
        filters: Set.of(_filters),
        // The archived chats over the main list; and the stories, out of
        // sight until the list is pulled down, held and let go.
        header: _list == const ChatListKey.main() ? _ArchiveRow(session: _s) : null,
        pullHeader: _stories && _list == const ChatListKey.main() ? StoriesBar(session: _s) : null,
        pullExtent: StoriesBar.height,
        jumper: widget.jumper,
      ),
    );
    return ListenableBuilder(
      listenable: _s.chats.foldersPulse,
      builder: (context, _) {
        final folders = _s.chats.folders.isEmpty ? 0.0 : _folderRow;
        return TweenAnimationBuilder<double>(
          tween: Tween(end: _showFilters ? _filterRow : 0),
          duration: Motion.medium,
          curve: Motion.curve,
          child: list,
          builder: (context, filters, list) => Scaffold(
            // The chats scroll on under the glass header.
            extendBodyBehindAppBar: true,
            appBar: GlassAppBar(
              appBar: glassAppBar(
                centerTitle: false,
                title: ListenableBuilder(
                  listenable: _s.chats.connectionPulse,
                  builder: (context, _) {
                    final c = connectionText(_s.chats.connectionState);
                    return FadeSwap(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        c.isEmpty ? tr('消息@@tab') : c,
                        key: ValueKey(c),
                        style: TextStyle(fontSize: c.isEmpty ? 28 : 20, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurface),
                      ),
                    );
                  },
                ),
                actions: [
                  TonalCircleButton(
                    icon: Icons.filter_alt_outlined,
                    active: _showFilters || _filters.isNotEmpty,
                    tooltip: tr('快捷筛选'),
                    onPressed: () => setState(() {
                      _showFilters = !_showFilters;
                      if (!_showFilters) _filters.clear();
                    }),
                  ),
                  TonalCircleButton(
                    icon: Icons.edit_outlined,
                    tooltip: tr('新对话'),
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ContactsPage(session: _s, pushed: true))),
                  ),
                  const SizedBox(width: 12),
                ],
              ),
              bottomHeight: folders + filters,
              bottom: Column(
                children: [
                  if (folders > 0)
                    SizedBox(
                      height: folders,
                      child: _FolderTabs(
                        session: _s,
                        selected: _list,
                        onSelected: (k, forward) => setState(() {
                          _list = k;
                          _forward = forward;
                        }),
                      ),
                    ),
                  SizedBox(
                    height: filters,
                    child: ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topCenter,
                        minHeight: _filterRow,
                        maxHeight: _filterRow,
                        child: Opacity(opacity: (filters / _filterRow).clamp(0.0, 1.0), child: _filterChips()),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            body: list,
          ),
        );
      },
    );
  }

  Widget _filterChips() => ListView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.fromLTRB(Space.page, 2, Space.page, 8),
    children: [
      for (final f in QuickFilter.values)
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: FilterChip(
            label: Text(_filterLabel(f)),
            selected: _filters.contains(f),
            visualDensity: VisualDensity.compact,
            onSelected: (v) => setState(() => v ? _filters.add(f) : _filters.remove(f)),
          ),
        ),
    ],
  );

  String _filterLabel(QuickFilter f) => switch (f) {
    QuickFilter.unread => tr('未读'),
    QuickFilter.private => tr('私聊'),
    QuickFilter.group => tr('群组'),
    QuickFilter.channel => tr('频道'),
    QuickFilter.bot => tr('机器人'),
  };
}

class _FolderTabs extends StatelessWidget {
  const _FolderTabs({required this.session, required this.selected, required this.onSelected});

  final Session session;
  final ChatListKey selected;

  /// The folder tapped, and whether it is to the right of the one shown.
  final void Function(ChatListKey key, bool forward) onSelected;

  @override
  Widget build(BuildContext context) {
    final chats = session.chats;
    return ListenableBuilder(
      listenable: chats.foldersPulse,
      builder: (context, _) {
        final folders = chats.folders;
        if (folders.isEmpty) return const SizedBox.shrink();
        final tabs = <(ChatListKey, String)>[for (final f in folders) (ChatListKey.folder(f.i('id')), f.o('name')?.o('text')?.s('text') ?? tr('文件夹'))];
        final mainPos = chats.mainListPosition.clamp(0, tabs.length);
        tabs.insert(mainPos, (const ChatListKey.main(), tr('全部')));
        final current = tabs.indexWhere((t) => t.$1 == selected);
        return ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(Space.page, 4, Space.page, 8),
          children: [
            for (final (i, (key, label)) in tabs.indexed)
              _FolderTab(
                label: label,
                unread: chats.unreadChats(key),
                selected: key == selected,
                onTap: key == selected ? () {} : () => onSelected(key, i > current),
                onLongPress: () => _folderActions(context, key),
              ),
          ],
        );
      },
    );
  }
}

extension on _FolderTabs {
  /// Held on a tab: change that folder, make another, or see them all.
  Future<void> _folderActions(BuildContext context, ChatListKey key) async {
    HapticFeedback.mediumImpact();
    final folderId = key.kind == 'chatListFolder' ? key.folderId : null;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (folderId != null) ListTile(leading: const Icon(Icons.edit_outlined), title: Text(tr('编辑文件夹')), onTap: () => Navigator.pop(context, 'edit')),
            ListTile(leading: const Icon(Icons.create_new_folder_outlined), title: Text(tr('新建文件夹')), onTap: () => Navigator.pop(context, 'new')),
            ListTile(leading: const Icon(Icons.folder_copy_outlined), title: Text(tr('管理文件夹')), onTap: () => Navigator.pop(context, 'all')),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => choice == 'all' ? ChatFoldersPage(session: session) : FolderEditPage(session: session, folderId: choice == 'edit' ? folderId : null),
      ),
    );
  }
}

class _FolderTab extends StatelessWidget {
  const _FolderTab({required this.label, required this.unread, required this.selected, required this.onTap, required this.onLongPress});

  final String label;
  final int unread;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final color = selected ? scheme.onPrimary : scheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLongPress,
        child: AnimatedContainer(
          duration: Motion.medium,
          curve: Motion.curve,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: selected ? scheme.primary : scheme.onSurface.withValues(alpha: dark ? 0.1 : 0.06),
            borderRadius: BorderRadius.circular(17),
          ),
          alignment: Alignment.center,
          child: Row(
            children: [
              AnimatedDefaultTextStyle(
                duration: Motion.medium,
                style: TextStyle(color: color, fontWeight: selected ? FontWeight.w600 : FontWeight.w500, fontSize: 14.5),
                child: Text(label),
              ),
              if (unread > 0) ...[
                const SizedBox(width: 6),
                AnimatedContainer(
                  duration: Motion.medium,
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: selected ? scheme.onPrimary.withValues(alpha: 0.25) : scheme.primary,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: FadeSwap(
                    scale: true,
                    child: Text(
                      '$unread',
                      key: ValueKey(unread),
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(color: scheme.onPrimary, fontSize: 11, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ArchiveRow extends StatelessWidget {
  const _ArchiveRow({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    const key = ChatListKey.archive();
    return ListenableBuilder(
      listenable: Listenable.merge([session.chats.listListenable(key), App.settings]),
      builder: (context, _) {
        final ids = session.chats.ordered(key);
        if (ids.isEmpty) return const SizedBox.shrink();
        final names = ids.take(4).map((id) => session.chats[id]?.s('title') ?? '').where((t) => t.isNotEmpty);
        final joined = listJoin(names);
        final theme = Theme.of(context);
        // Laid out as the chats under it are (chat_list.dart): the same avatar
        // size, the same gaps, the same two lines.
        final compact = App.settings.compactList;
        final avatarSize = (compact ? const [36.0, 42.0, 48.0] : const [44.0, 54.0, 62.0])[App.settings.listAvatarSize.clamp(0, 2)];
        return Material(
          color: theme.colorScheme.surface,
          child: InkWell(
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => Scaffold(
                  appBar: FloatingAppBar(title: Text(tr('已归档的对话'))),
                  body: ChatListView(session: session, listKey: key),
                ),
              ),
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(Space.page, compact ? 6 : 8, Space.page, compact ? 6 : 8),
              child: Row(
                children: [
                  IconAvatar(icon: Icons.archive_outlined, size: avatarSize),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr('已归档的对话'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600, fontSize: 16),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          joined,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Global search: chats, public usernames and message text.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.session});

  final Session session;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _controller = TextEditingController();
  Timer? _debounce;
  int _generation = 0;
  String _query = '';
  List<int> _chats = [];
  List<int> _public = [];
  List<Json> _messages = [];
  bool _searching = false;

  /// Before anything is typed: the people written to most, chats found by
  /// search before, and chats opened lately.
  List<int> _top = [];
  List<int> _recentFound = [];
  List<int> _recentOpened = [];

  Session get _s => widget.session;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    _loadSuggestions();
  }

  Future<void> _loadSuggestions() async {
    Future<List<int>> ids(String method, Json params) async {
      try {
        return (await _s.send(method, params)).li('chat_ids');
      } catch (_) {
        return const [];
      }
    }

    final results = await Future.wait([
      ids('getTopChats', {
        'category': {'@type': 'topChatCategoryUsers'},
        'limit': 10,
      }),
      ids('getRecentlyFoundChats', {'limit': 20}),
      ids('getRecentlyOpenedChats', {'limit': 20}),
    ]);
    if (!mounted) return;
    setState(() {
      _top = results[0];
      _recentFound = results[1];
      _recentOpened = results[2];
    });
  }

  /// Opens a chat found here, and remembers it among those found.
  void _openFound(int id) {
    _s.post('addRecentlyFoundChat', {'chat_id': id});
    openChat(context, _s, id);
  }

  Future<void> _removeTop(int id) async {
    if (!await confirm(context, tr('不再在常用联系人里显示？'), message: chatTitle(_s, _s.chats[id] ?? const {}), ok: tr('移除'))) return;
    try {
      await _s.send('removeTopChat', {
        'category': {'@type': 'topChatCategoryUsers'},
        'chat_id': id,
      });
      if (mounted) setState(() => _top = [..._top]..remove(id));
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _clearFound() async {
    try {
      await _s.send('clearRecentlyFoundChats');
      if (mounted) setState(() => _recentFound = []);
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  /// What shows before anything is typed.
  Widget _suggestions(ThemeData theme) {
    final recent = _recentFound.isNotEmpty ? _recentFound : _recentOpened;
    if (!App.settings.shows(Tidied.searchSuggestions) || (_top.isEmpty && recent.isEmpty)) {
      return CenteredMessage(icon: Icons.search, title: tr('输入关键词开始搜索'));
    }
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (_top.isNotEmpty) ...[
          _section(theme, tr('常用联系人')),
          SizedBox(
            height: 96,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              children: [
                for (final id in _top)
                  if (_s.chats[id] case final chat?)
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _openFound(id),
                      onLongPress: () => _removeTop(id),
                      child: SizedBox(
                        width: 72,
                        child: Column(
                          children: [
                            ChatAvatar(session: _s, chatId: id, size: 52),
                            const SizedBox(height: 6),
                            Text(chatTitle(_s, chat).split(' ').first, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ],
        if (recent.isNotEmpty)
          Container(
            width: double.infinity,
            color: theme.colorScheme.surfaceContainerLow,
            padding: const EdgeInsets.fromLTRB(16, 2, 4, 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _recentFound.isNotEmpty ? tr('最近搜索') : tr('最近打开'),
                    style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                if (_recentFound.isNotEmpty)
                  TextButton(
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                    onPressed: _clearFound,
                    child: Text(tr('清除')),
                  ),
              ],
            ),
          ),
        for (final id in recent) _chatRow(id),
      ],
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged() {
    // Pinyin and other input methods spell a word before it is typed; wait for it.
    if (isComposing(_controller.value)) return;
    final q = _controller.text.trim();
    if (q == _query) return;
    _query = q;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => _search(q));
  }

  Future<void> _search(String q) async {
    final gen = ++_generation;
    if (q.isEmpty) {
      setState(() {
        _chats = [];
        _public = [];
        _messages = [];
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);

    Future<void> part(Future<void> Function() run) async {
      try {
        await run();
      } catch (_) {}
    }

    await Future.wait([
      part(() async {
        final local = await _s.send('searchChats', {'query': q, 'limit': 20});
        final server = await _s.send('searchChatsOnServer', {'query': q, 'limit': 20});
        if (gen != _generation || !mounted) return;
        setState(() => _chats = {...local.li('chat_ids'), ...server.li('chat_ids')}.toList());
      }),
      part(() async {
        if (q.length < 4) return;
        final r = await _s.send('searchPublicChats', {'query': q});
        if (gen != _generation || !mounted) return;
        setState(() => _public = r.li('chat_ids'));
      }),
      part(() async {
        final r = await _s.send('searchMessages', {'query': q, 'offset': '', 'limit': 40});
        if (gen != _generation || !mounted) return;
        setState(() => _messages = r.l('messages'));
      }),
    ]);
    if (gen == _generation && mounted) setState(() => _searching = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final public = _public.where((id) => !_chats.contains(id)).toList();
    final empty = _chats.isEmpty && public.isEmpty && _messages.isEmpty;
    return Scaffold(
      appBar: FloatingAppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(hintText: tr('搜索对话、用户名或消息'), filled: false, border: InputBorder.none),
        ),
        bottom: SearchProgress(_searching),
      ),
      body: _query.isEmpty
          ? _suggestions(theme)
          : empty
          ? CenteredMessage(icon: Icons.search, title: _searching ? tr('搜索中…') : tr('没有找到结果'))
          : ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                if (_chats.isNotEmpty) _section(theme, tr('对话')),
                for (final id in _chats) _chatRow(id),
                if (public.isNotEmpty) _section(theme, tr('全局搜索')),
                for (final id in public) _chatRow(id),
                if (_messages.isNotEmpty) _section(theme, tr('消息@@search')),
                for (final m in _messages)
                  ListTile(
                    leading: ChatAvatar(session: _s, chatId: m.i('chat_id'), size: 44),
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _s.chats[m.i('chat_id')]?.s('title') ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        Text(formatListDate(m.i('date')), style: theme.textTheme.bodySmall),
                      ],
                    ),
                    subtitle: Text(messagePreview(_s, m), maxLines: 2, overflow: TextOverflow.ellipsis),
                    onTap: () => openChat(context, _s, m.i('chat_id'), focusMessageId: m.i('id')),
                  ),
              ],
            ),
    );
  }

  Widget _section(ThemeData theme, String title) => Container(
    width: double.infinity,
    color: theme.colorScheme.surfaceContainerLow,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    child: Text(title, style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
  );

  Widget _chatRow(int id) {
    final chat = _s.chats[id];
    if (chat == null) return const SizedBox.shrink();
    final type = chat.o('type');
    String subtitle;
    if (isPrivateChat(chat)) {
      final u = _s.users.users[privateUserId(chat)];
      final un = usernameOf(u);
      subtitle = un != null ? '@$un' : userStatusText(u);
    } else {
      final sg = _s.users.supergroups[type?.i('supergroup_id') ?? 0];
      final un = usernameOf(sg);
      final count = sg?.i('member_count') ?? 0;
      subtitle = [if (un != null) '@$un', if (count > 0) memberCountText(count, channel: isChannelChat(chat))].join(' · ');
    }
    return ListTile(
      leading: ChatAvatar(session: _s, chatId: id, size: 44),
      title: Text(chatTitle(_s, chat), maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: subtitle.isEmpty ? null : Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: () => _openFound(id),
    );
  }
}

/// Contact list for starting a private chat.
