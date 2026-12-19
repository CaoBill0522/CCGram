import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../app.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/stores.dart';
import '../../td/td_json.dart';
import '../ai/ai_sheets.dart';
import '../chat/chat_page.dart';
import '../chat/forum_topics_page.dart';
import '../widgets/custom_emoji.dart';
import '../widgets/design.dart';
import '../widgets/dust.dart';
import '../widgets/motion.dart';
import '../widgets/pull_reveal.dart';
import '../widgets/td_widgets.dart';
import '../../l10n/l10n.dart';

/// Opens a chat: a group with topics on its list of topics, or, given a
/// message, on the topic that has it.
void openChat(BuildContext context, Session session, int chatId, {int? focusMessageId}) {
  final chat = session.chats[chatId];
  if (focusMessageId != null && isForumChat(session, chat) && chat!.b('view_as_topics')) {
    openMessageInTopic(context, session, chatId, focusMessageId);
    return;
  }
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => focusMessageId == null ? chatScreen(session, chatId) : ChatPage(session: session, chatId: chatId, focusMessageId: focusMessageId),
    ),
  );
}

enum QuickFilter { unread, private, group, channel, bot }

/// Lets the home page ask the chat list on screen to bring the next unread chat
/// to the top, as long-pressing the 消息 tab does.
class ChatListJumper {
  _ChatListViewState? _view;

  /// False when no chat is unread.
  Future<bool> nextUnread() async => await _view?._nextUnread() ?? false;
}

/// One chat list (main, archive or a folder) with optional local quick filters.
class ChatListView extends StatefulWidget {
  const ChatListView({
    super.key,
    required this.session,
    required this.listKey,
    this.filters = const {},
    this.header,
    this.pullHeader,
    this.pullExtent = 0,
    this.jumper,
  });

  final Session session;
  final ChatListKey listKey;
  final Set<QuickFilter> filters;
  final Widget? header;

  /// Kept out of sight over the list, [pullExtent] tall, and brought out only
  /// by pulling the list down, holding and letting go (the stories).
  final Widget? pullHeader;
  final double pullExtent;
  final ChatListJumper? jumper;

  @override
  State<ChatListView> createState() => _ChatListViewState();
}

/// How a row comes into its place: gliding from [shift] rows away, or, when it
/// jumped there, fading in.
typedef _RowMotion = ({DateTime at, int shift});

/// Chats the user is deleting or leaving, and when: once gone from the list,
/// each stays where it was for a moment, breaking up into dust.
final Map<int, DateTime> _deleting = {};

/// Has [chatId]'s row break up into dust when it leaves the chat list, for a
/// chat the user is deleting or leaving.
void dustChatOnRemoval(int chatId) => _deleting[chatId] = DateTime.now();

const _dustTime = Duration(milliseconds: 1000);

class _ChatListViewState extends State<ChatListView> {
  final _scroll = ScrollController();

  /// The chats as last laid out, to see how they moved since.
  List<int> _shown = const [];
  final Map<int, _RowMotion> _motion = {};
  bool _rebase = false;

  /// When the first chats came in after the list was still loading: they cascade
  /// in. Only that first time, and only for the whole list: a filter that matched
  /// nothing and is cleared again is no first load.
  DateTime? _introAt;
  bool _waited = false;
  bool _everShown = false;

  /// Each chat's row as last handed out. Handing out the very same widget again
  /// tells Flutter the row has nothing new, so only rows that moved or changed are
  /// rebuilt; a row's own content keeps itself up to date.
  final Map<int, Widget> _rows = {};

  /// Where each chat is in the list, so a row that moved is kept, not made anew.
  Map<int, int> _indexOf = const {};

  /// Whether the list is in sight. While a chat is open over it, or another tab is
  /// shown, changes wait rather than costing frames: coming back into sight rebuilds
  /// it anyway, with whatever changed meanwhile.
  bool _visible = true;

  /// Deleted chats still shown while they break up, and when each left the list.
  final Map<int, DateTime> _goneAt = {};

  late Listenable _source;

  Session get _s => widget.session;

  /// The rows on screen (or just off it), to find where a chat is.
  final Map<int, BuildContext> _rowContexts = {};

  /// The chat jumped to last and where the list stopped: near the end of the list
  /// a chat cannot reach the top, and the next jump has to go on past it anyway.
  int _jumpedTo = -1;
  double? _jumpedAt;

  /// The chat a jump went to, lit up for a moment so it can be told apart.
  final _flash = ValueNotifier<int?>(null);

  @override
  void initState() {
    super.initState();
    widget.jumper?._view = this;
    _source = _s.chats.listListenable(widget.listKey)..addListener(_onListChanged);
    _s.chats.loadMore(widget.listKey);
    _scroll.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(ChatListView old) {
    super.didUpdateWidget(old);
    widget.jumper?._view = this;
    if (old.listKey != widget.listKey) {
      _source.removeListener(_onListChanged);
      _source = _s.chats.listListenable(widget.listKey)..addListener(_onListChanged);
      _s.chats.loadMore(widget.listKey);
      _rows.clear();
    }
    // Another filter is another list, not chats moving about.
    if (!setEquals(old.filters, widget.filters)) _rebase = true;
  }

  void _onListChanged() {
    if (mounted && _visible) setState(() {});
  }

  /// Notes which rows moved since the last layout, so they glide into place.
  void _track(List<int> ids) {
    final now = DateTime.now();
    _motion.removeWhere((_, m) => now.difference(m.at) > Motion.long);
    if (ids.isEmpty && widget.filters.isEmpty) _waited = true;
    if (ids.isNotEmpty && !_everShown) {
      _everShown = true;
      if (_waited) _introAt = now;
    }
    if (_rebase) {
      _rebase = false;
    } else {
      final moves = listMoves(_shown, ids);
      for (final id in moves.jumped) {
        _motion[id] = (at: now, shift: 0);
      }
      moves.shifted.forEach((id, by) => _motion[id] = (at: now, shift: by));
    }
    _shown = ids;
    _indexOf = {for (var i = 0; i < ids.length; i++) ids[i]: i};
    if (_rows.length > ids.length + 50) _rows.removeWhere((id, _) => !_indexOf.containsKey(id));
  }

  /// [ids] with the chats the user just deleted put back where they were, for as
  /// long as they take to break up into dust. The rows under them then glide up.
  List<int> _keepLeaving(List<int> ids) {
    final now = DateTime.now();
    _deleting.removeWhere((_, at) => now.difference(at) > const Duration(seconds: 15));
    _goneAt.removeWhere((id, at) => now.difference(at) >= _dustTime);
    if (_deleting.isEmpty) return ids;
    final present = ids.toSet();
    List<int>? out;
    for (final id in _deleting.keys.toList()) {
      if (present.contains(id)) continue;
      final at = _shown.indexOf(id);
      final gone = _goneAt[id];
      if (gone == null) {
        // Only a row that was in sight in this list breaks up; it goes just once.
        _deleting.remove(id);
        if (at < 0 || !_visible) continue;
        _goneAt[id] = now;
        Timer(_dustTime, () {
          if (mounted) setState(() {});
        });
      }
      if (at < 0) continue;
      out ??= [...ids];
      out.insert(math.min(at, out.length), id);
    }
    return out ?? ids;
  }

  // Keyed by the chat id alone: findChildIndexCallback finds moved rows by it.
  Widget _row(int index, int id) => _RowAnchor(
    key: ValueKey(id),
    id: id,
    contexts: _rowContexts,
    flash: _flash,
    child: _goneAt.containsKey(id)
        ? DustOut(
            leaving: true,
            fold: false,
            duration: _dustTime,
            child: ChatTile(session: _s, chatId: id, listKey: widget.listKey),
          )
        : _motionRow(index, id),
  );

  Widget _motionRow(int index, int id) {
    final m = _motion[id];
    if (m != null) {
      final tile = ChatTile(session: _s, chatId: id, listKey: widget.listKey);
      // Rows that made room glide over; the one that jumped fades in where it landed.
      // Rows are kept as they move, so each move (a new time) plays again.
      return m.shift != 0
          ? Appear(key: ValueKey(id), since: m.at, replay: true, fade: false, offset: Offset(0, m.shift.toDouble()), child: tile)
          : Appear(key: ValueKey(id), since: m.at, replay: true, scale: 0.96, child: tile);
    }
    final intro = _introAt;
    if (intro != null && index <= 12 && DateTime.now().difference(intro) < const Duration(seconds: 1)) {
      return Appear(
        key: ValueKey(id),
        since: intro.add(Duration(milliseconds: 30 * index)),
        offset: const Offset(0, 0.4),
        child: ChatTile(session: _s, chatId: id, listKey: widget.listKey),
      );
    }
    return _rows[id] ??= Appear(
      key: ValueKey(id),
      child: ChatTile(session: _s, chatId: id, listKey: widget.listKey),
    );
  }

  @override
  void dispose() {
    if (widget.jumper?._view == this) widget.jumper!._view = null;
    _flash.dispose();
    _source.removeListener(_onListChanged);
    _scroll.dispose();
    super.dispose();
  }

  /// Where [box] has to be scrolled to for it to sit just under the header.
  double _offsetFor(RenderBox box) => RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset - MediaQuery.paddingOf(context).top;

  /// The index of the chat at the top of the list as it is scrolled; -1 at the start.
  int _topIndex() {
    if (!_scroll.hasClients || _scroll.offset <= 1) return -1;
    var top = -1;
    var best = double.negativeInfinity;
    _rowContexts.forEach((id, ctx) {
      final box = ctx.findRenderObject();
      final index = _indexOf[id];
      if (box is! RenderBox || !box.attached || index == null) return;
      final at = _offsetFor(box);
      if (at <= _scroll.offset + 1 && at > best) {
        best = at;
        top = index;
      }
    });
    return top;
  }

  /// Brings the next unread chat below the one at the top up under the header,
  /// going round to the first at the end; chats that are not muted first, as in WeChat.
  Future<bool> _nextUnread() async {
    final chats = _s.chats;
    final ids = _shown;
    final unread = [
      for (var i = 0; i < ids.length; i++)
        if (chats[ids[i]] != null && chatHasUnread(chats[ids[i]]!)) i,
    ];
    if (unread.isEmpty || !_scroll.hasClients) return false;
    final loud = unread.where((i) => !isChatMuted(_s, chats[ids[i]]!)).toList();
    final pool = loud.isNotEmpty ? loud : unread;
    var top = _topIndex();
    // Not scrolled since the last jump: go on from the chat it went to.
    if (_jumpedAt != null && (_scroll.offset - _jumpedAt!).abs() < 2 && _jumpedTo > top) top = _jumpedTo;
    final next = pool.firstWhere((i) => i > top, orElse: () => pool.first);
    final id = ids[next];
    var ctx = _rowContexts[id];
    if (ctx == null) {
      // Not built yet: scroll about there, judging by the rows that are, then exactly.
      final heights = [
        for (final c in _rowContexts.values)
          if (c.findRenderObject() case final RenderBox b when b.hasSize) b.size.height,
      ];
      final row = heights.isEmpty ? 76.0 : heights.reduce((a, b) => a + b) / heights.length;
      final p = _scroll.position;
      _scroll.jumpTo((next * row).clamp(p.minScrollExtent, p.maxScrollExtent));
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return true;
      ctx = _rowContexts[id];
    }
    if (ctx == null || !ctx.mounted) return true;
    final box = ctx.findRenderObject();
    if (box is! RenderBox || !box.attached) return true;
    final p = _scroll.position;
    await _scroll.animateTo(_offsetFor(box).clamp(p.minScrollExtent, p.maxScrollExtent), duration: Motion.long, curve: Motion.curve);
    _jumpedTo = next;
    _jumpedAt = _scroll.hasClients ? _scroll.offset : null;
    _flash
      ..value = null
      ..value = id;
    return true;
  }

  void _onScroll() {
    if (_scroll.position.extentAfter < 600) _s.chats.loadMore(widget.listKey);
  }

  bool _passes(Json chat) {
    for (final f in widget.filters) {
      final ok = switch (f) {
        QuickFilter.unread => chat.i('unread_count') > 0 || chat.b('is_marked_as_unread'),
        QuickFilter.private => isPrivateChat(chat) && !isBotChat(_s, chat),
        QuickFilter.group => isGroupChat(chat),
        QuickFilter.channel => isChannelChat(chat),
        QuickFilter.bot => isBotChat(_s, chat),
      };
      if (!ok) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    _visible = TickerMode.valuesOf(context).enabled;
    final chats = _s.chats;
    var ids = chats.ordered(widget.listKey);
    if (widget.filters.isNotEmpty) {
      ids = [
        for (final id in ids)
          if (chats[id] != null && _passes(chats[id]!)) id,
      ];
      // A filtered view may be much shorter than what is loaded; keep paging in the background.
      if (ids.length < 15 && !chats.allLoaded(widget.listKey)) chats.loadMore(widget.listKey);
    }
    final loading = chats.isLoading(widget.listKey);
    final header = widget.header;
    ids = _keepLeaving(ids);
    _track(ids);
    final pull = widget.pullHeader;
    if (pull == null) return _list(ids, loading, [?header], 0, null);
    return PullRevealList(
      controller: _scroll,
      hidden: pull,
      extent: widget.pullExtent,
      builder: (context, slot, filler, physics) => _list(ids, loading, [slot, ?header], filler, physics),
    );
  }

  /// The chats under [lead], with [filler] more room at the end.
  Widget _list(List<int> ids, bool loading, List<Widget> lead, double filler, ScrollPhysics? physics) {
    if (ids.isEmpty && !loading) {
      return ListView(
        controller: _scroll,
        physics: physics,
        children: [
          ...lead,
          Padding(
            padding: const EdgeInsets.only(top: 80),
            child: CenteredMessage(icon: Icons.forum_outlined, title: widget.filters.isEmpty ? tr('这里还没有对话') : tr('没有符合筛选条件的对话')),
          ),
          if (filler > 0) SizedBox(height: filler),
        ],
      );
    }
    final extra = lead.length;
    return ListView.builder(
      controller: _scroll,
      physics: physics,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: ids.length + extra + 1,
      findChildIndexCallback: (key) {
        final i = key is ValueKey<int> ? _indexOf[key.value] : null;
        return i == null ? null : i + extra;
      },
      itemBuilder: (context, index) {
        if (index < extra) return lead[index];
        final i = index - extra;
        if (i >= ids.length) {
          return SizedBox(
            height: 64 + filler,
            child: loading ? const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))) : null,
          );
        }
        return _row(i, ids[i]);
      },
    );
  }
}

/// Notes where a chat's row is while it is built, for [ChatListJumper], and lights
/// the row up for a moment when a jump lands on it.
class _RowAnchor extends StatefulWidget {
  const _RowAnchor({super.key, required this.id, required this.contexts, required this.flash, required this.child});

  final int id;
  final Map<int, BuildContext> contexts;
  final ValueListenable<int?> flash;
  final Widget child;

  @override
  State<_RowAnchor> createState() => _RowAnchorState();
}

class _RowAnchorState extends State<_RowAnchor> with SingleTickerProviderStateMixin {
  late final _glow = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void initState() {
    super.initState();
    widget.contexts[widget.id] = context;
    widget.flash.addListener(_onFlash);
  }

  void _onFlash() {
    if (widget.flash.value == widget.id) _glow.forward(from: 0);
  }

  @override
  void didUpdateWidget(_RowAnchor old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id && old.contexts[old.id] == context) old.contexts.remove(old.id);
    widget.contexts[widget.id] = context;
    if (old.flash != widget.flash) {
      old.flash.removeListener(_onFlash);
      widget.flash.addListener(_onFlash);
    }
  }

  @override
  void dispose() {
    if (widget.contexts[widget.id] == context) widget.contexts.remove(widget.id);
    widget.flash.removeListener(_onFlash);
    _glow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return AnimatedBuilder(
      animation: _glow,
      builder: (context, child) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(color: primary.withValues(alpha: _glow.isAnimating ? 0.16 * (1 - Curves.easeIn.transform(_glow.value)) : 0)),
        child: child,
      ),
      child: widget.child,
    );
  }
}

class ChatTile extends StatelessWidget {
  const ChatTile({super.key, required this.session, required this.chatId, required this.listKey, this.onTap});

  final Session session;
  final int chatId;
  final ChatListKey listKey;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final chats = session.chats;
    final userId = chats[chatId] == null ? 0 : privateUserId(chats[chatId]!);
    return ListenableBuilder(
      listenable: Listenable.merge([
        chats.chatListenable(chatId),
        if (userId != 0) session.users.userListenable(userId),
        session.topics.listenable(chatId),
        App.settings,
      ]),
      builder: (context, _) {
        final chat = chats[chatId];
        if (chat == null) return const SizedBox.shrink();
        return _build(context, chat);
      },
    );
  }

  Widget _build(BuildContext context, Json chat) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final settings = App.settings;
    final compact = settings.compactList;
    final last = chat.o('last_message');
    final unread = chat.i('unread_count');
    final muted = isChatMuted(session, chat);
    final pinned = session.chats.positionIn(chat, listKey)?.b('is_pinned') ?? false;
    final user = session.users.users[privateUserId(chat)];
    final online = isUserOnline(user) && !isSavedMessages(session, chat) && user?.o('type')?.type == 'userTypeRegular';
    final verified = (user ?? _supergroupOf(chat))?.o('verification_status')?.b('is_verified') ?? false;

    final preview = _preview(context, chat, last);
    final previewText = last == null ? '' : messagePreview(session, last);
    final highlighted = unread > 0 && settings.matchesHighlight(previewText);

    Widget? status;
    if (last != null && last.b('is_outgoing') && !isSavedMessages(session, chat) && chat.o('draft_message') == null) {
      final sending = last.o('sending_state');
      final IconData icon;
      final Widget mark;
      if (sending?.type == 'messageSendingStateFailed') {
        icon = Icons.error;
        mark = Icon(icon, size: 16, color: scheme.error);
      } else if (sending != null) {
        icon = Icons.schedule;
        mark = Icon(icon, size: 15, color: scheme.outline);
      } else {
        final read = last.i('id') <= chat.i('last_read_outbox_message_id');
        icon = read ? Icons.done_all : Icons.done;
        mark = Icon(icon, size: 17, color: scheme.primary);
      }
      // The tick changes with a little pop, as the message is sent and then read.
      status = FadeSwap(
        scale: true,
        child: KeyedSubtree(key: ValueKey(icon), child: mark),
      );
    }

    final badges = <Widget>[
      if (chat.i('unread_mention_count') > 0) CountBadge(color: scheme.primary, foreground: scheme.onPrimary, child: const Text('@')),
      // Red for unread, as in WeChat; grey when the chat is muted.
      if (unread > 0)
        CountBadge(
          color: muted ? scheme.outline : scheme.error,
          foreground: muted ? scheme.surface : scheme.onError,
          child: FadeSwap(scale: true, child: Text(unread > 999 ? '999+' : '$unread', key: ValueKey(unread))),
        )
      else if (chat.b('is_marked_as_unread'))
        CountBadge(color: muted ? scheme.outline : scheme.error, foreground: scheme.onError, child: const SizedBox(width: 2))
      else if (pinned)
        Icon(Icons.push_pin, size: 16, color: scheme.outline),
    ];

    // 个性化 (CCGram 特性) sets small, medium or large; the compact list keeps them smaller.
    final avatarSize = (compact ? const [36.0, 42.0, 48.0] : const [44.0, 54.0, 62.0])[settings.listAvatarSize.clamp(0, 2)];
    // Opaque, so rows gliding past one another do not show through.
    return Material(
      color: highlighted
          ? Color.alphaBlend(scheme.tertiaryContainer.withValues(alpha: 0.35), scheme.surface)
          : (pinned ? scheme.surfaceContainerLow : scheme.surface),
      child: InkWell(
        onTap: onTap ?? () => openChat(context, session, chatId),
        onLongPress: () => showChatMenu(context, session, chatId, listKey),
        child: Padding(
          padding: EdgeInsets.fromLTRB(Space.page, compact ? 6 : 8, Space.page, compact ? 6 : 8),
          child: Row(
            children: [
              Stack(
                children: [
                  ChatAvatar(session: session, chatId: chatId, size: avatarSize),
                  if (online)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          color: const Color(0xFF34C759),
                          shape: BoxShape.circle,
                          border: Border.all(color: scheme.surface, width: 2),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              if (isSecretChat(chat))
                                const Padding(
                                  padding: EdgeInsets.only(right: 3),
                                  child: Icon(Icons.lock, size: 15, color: Color(0xFF34A853)),
                                ),
                              Flexible(
                                child: Text(
                                  chatTitle(session, chat),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 16,
                                    color: isSecretChat(chat) ? const Color(0xFF34A853) : null,
                                  ),
                                ),
                              ),
                              if (verified)
                                Padding(
                                  padding: const EdgeInsets.only(left: 3),
                                  child: Icon(Icons.verified, size: 15, color: scheme.primary),
                                ),
                              EmojiStatusBadge(session: session, status: chatEmojiStatus(session, chat), size: 17),
                              if (muted)
                                Padding(
                                  padding: const EdgeInsets.only(left: 3),
                                  child: Icon(Icons.volume_off, size: 14, color: scheme.outline),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        ?status,
                        const SizedBox(width: 3),
                        Text(
                          formatListDate(_dateOf(chat, last)),
                          style: theme.textTheme.bodySmall?.copyWith(color: unread > 0 && !muted ? scheme.primary : scheme.outline),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: compact ? 20 : 40,
                            child: Align(
                              alignment: Alignment.topLeft,
                              child: FadeSwap(alignment: Alignment.topLeft, child: preview),
                            ),
                          ),
                        ),
                        if (highlighted)
                          Padding(
                            padding: const EdgeInsets.only(left: 4, top: 1),
                            child: Icon(Icons.label_important, size: 16, color: scheme.tertiary),
                          ),
                        for (final b in badges) Padding(padding: const EdgeInsets.only(left: 4, top: 1), child: b),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Json? _supergroupOf(Json chat) {
    final type = chat.o('type');
    return type?.type == 'chatTypeSupergroup' ? session.users.supergroups[type!.i('supergroup_id')] : null;
  }

  int _dateOf(Json chat, Json? last) {
    final draft = chat.o('draft_message');
    if (draft != null && draft.i('date') > (last?.i('date') ?? 0)) return draft.i('date');
    return last?.i('date') ?? 0;
  }

  Widget _preview(BuildContext context, Json chat, Json? last) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final lines = App.settings.compactList ? 1 : 2;
    final base = theme.textTheme.bodyMedium!.copyWith(color: scheme.onSurfaceVariant, height: 1.3);

    final typing = session.chats.typingIn(chatId);
    if (typing.isNotEmpty) {
      final who = isPrivateChat(chat) ? '' : '${userDisplayName(session.users.users[typing.first.senderId])} ';
      return Text(
        '$who${chatActionText(typing.first.action)}',
        key: const ValueKey('typing'),
        maxLines: 1,
        style: base.copyWith(color: scheme.primary),
      );
    }

    final draft = chat.o('draft_message')?.o('content');
    final draftText = draft?.type == 'draftMessageContentText' ? (draft!.o('text')?.s('text') ?? '') : '';
    if (draftText.isNotEmpty) {
      return Text.rich(
        key: const ValueKey('draft'),
        TextSpan(
          children: [
            TextSpan(
              text: tr('草稿：'),
              style: TextStyle(color: scheme.error),
            ),
            TextSpan(text: draftText.replaceAll('\n', ' ')),
          ],
        ),
        maxLines: lines,
        overflow: TextOverflow.ellipsis,
        style: base,
      );
    }

    if (last == null) return const SizedBox.shrink();
    final text = messagePreview(session, last);
    // A group with topics: which topic the last message is in.
    final topicName = isForumChat(session, chat) ? (session.topics.infoOf(last)?.s('name') ?? '') : '';
    String prefix = '';
    final isService = serviceText(session, last) != null;
    if (!isService && !isChannelChat(chat)) {
      if (last.b('is_outgoing') && !isSavedMessages(session, chat)) {
        prefix = tr('你：');
      } else if (isGroupChat(chat)) {
        final name = senderName(session, last.o('sender_id'));
        if (name.isNotEmpty) prefix = colon(name.split(' ').first, '');
      }
    }
    // A new last message fades in over the one before. Keyed by what it says, so a
    // message that only got its final id once sent does not flicker.
    return Text.rich(
      key: ValueKey('$topicName$prefix$text'),
      TextSpan(
        children: [
          if (topicName.isNotEmpty)
            TextSpan(
              text: '# $topicName  ',
              style: TextStyle(color: scheme.onSurface.withValues(alpha: 0.85), fontWeight: FontWeight.w500),
            ),
          if (prefix.isNotEmpty)
            TextSpan(
              text: prefix,
              style: TextStyle(color: scheme.onSurface.withValues(alpha: 0.85)),
            ),
          TextSpan(text: text),
        ],
      ),
      maxLines: lines,
      overflow: TextOverflow.ellipsis,
      style: base,
    );
  }
}

/// Long-press actions for a chat in a list.
/// Whether [chat] shows as unread in the list.
bool chatHasUnread(Json chat) => chat.i('unread_count') > 0 || chat.b('is_marked_as_unread');

/// Marks [chat] read.
Future<void> markChatRead(Session s, Json chat) async {
  final chatId = chat.i('id');
  final last = chat.o('last_message');
  if (!(s.addon?.readChat(chat) ?? false)) {
    if (last != null) {
      await s.send('viewMessages', {
        'chat_id': chatId,
        'message_ids': [last.i('id')],
        'source': {'@type': 'messageSourceChatList'},
        'force_read': true,
      });
    }
    if (chat.i('unread_mention_count') > 0) s.post('readAllChatMentions', {'chat_id': chatId});
  }
  if (chat.b('is_marked_as_unread')) {
    await s.send('toggleChatIsMarkedAsUnread', {'chat_id': chatId, 'is_marked_as_unread': false});
  }
}

/// Marks every chat read, archived ones included. Returns how many showed as
/// unread. Telegram reads whole lists itself, chats not loaded yet included.
Future<int> markAllRead(Session s) async {
  final lists = [const ChatListKey.main(), const ChatListKey.archive()];
  final unread = <int>{
    for (final key in lists)
      for (final id in s.chats.ordered(key))
        if (s.chats[id] != null && chatHasUnread(s.chats[id]!)) id,
  };
  final count = unread.isNotEmpty ? unread.length : s.chats.unreadChats(lists[0]) + s.chats.unreadChats(lists[1]);
  if (count == 0) return 0;
  if (s.addon?.readsChatsItself ?? false) {
    for (final id in unread) {
      // Still there: a chat can go while the one before it is being read.
      final chat = s.chats[id];
      if (chat != null) await markChatRead(s, chat);
    }
    return count;
  }
  for (final key in lists) {
    try {
      await s.send('readChatList', {'chat_list': key.toJson()});
    } catch (_) {
      // Older servers or the demo: one chat at a time, for those loaded.
      for (final id in unread) {
        final chat = s.chats[id];
        if (chat != null && s.chats.positionIn(chat, key) != null) await markChatRead(s, chat);
      }
    }
  }
  // Read whole lists leave the "marked as unread" flag alone.
  for (final id in unread) {
    final chat = s.chats[id];
    if (chat != null && chat.b('is_marked_as_unread')) {
      await s.send('toggleChatIsMarkedAsUnread', {'chat_id': id, 'is_marked_as_unread': false});
    }
  }
  return count;
}

Future<void> showChatMenu(BuildContext context, Session s, int chatId, ChatListKey listKey) async {
  final chat = s.chats[chatId];
  if (chat == null) return;
  final pinned = s.chats.positionIn(chat, listKey)?.b('is_pinned') ?? false;
  final muted = isChatMuted(s, chat);
  final hasUnread = chat.i('unread_count') > 0 || chat.b('is_marked_as_unread');
  final archived = s.chats.positionIn(chat, const ChatListKey.archive()) != null;

  final action = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: ChatAvatar(session: s, chatId: chatId, size: 40),
            title: Text(chatTitle(s, chat), maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const Divider(),
          if (App.ai.enabled && chat.i('unread_count') > 0 && !isSecretChat(chat)) _item(context, Icons.auto_awesome, tr('AI 摘要未读消息'), 'summary'),
          _item(context, hasUnread ? Icons.mark_chat_read_outlined : Icons.mark_chat_unread_outlined, hasUnread ? tr('标为已读') : tr('标为未读'), 'read'),
          _item(context, pinned ? Icons.push_pin_outlined : Icons.push_pin, pinned ? tr('取消置顶') : tr('置顶'), 'pin'),
          _item(context, muted ? Icons.volume_up_outlined : Icons.volume_off_outlined, muted ? tr('取消静音') : tr('静音'), 'mute'),
          _item(context, archived ? Icons.unarchive_outlined : Icons.archive_outlined, archived ? tr('取消归档') : tr('归档'), 'archive'),
          _item(context, Icons.delete_outline, isPrivateChat(chat) ? tr('删除对话') : tr('退出并删除'), 'delete', destructive: true),
        ],
      ),
    ),
  );
  if (action == null || !context.mounted) return;

  try {
    switch (action) {
      case 'summary':
        showUnreadSummary(context, s, chatId);
      case 'read':
        if (hasUnread) {
          await markChatRead(s, chat);
        } else {
          await s.send('toggleChatIsMarkedAsUnread', {'chat_id': chatId, 'is_marked_as_unread': true});
        }
      case 'pin':
        await s.send('toggleChatIsPinned', {'chat_list': listKey.toJson(), 'chat_id': chatId, 'is_pinned': !pinned});
      case 'mute':
        await toggleMuteWithPicker(context, s, chat);
      case 'archive':
        await s.send('addChatToList', {'chat_id': chatId, 'chat_list': (archived ? const ChatListKey.main() : const ChatListKey.archive()).toJson()});
      case 'delete':
        final ok = await confirm(
          context,
          isPrivateChat(chat) ? tr('删除与「{chatTitle}」的对话？', {'chatTitle': chatTitle(s, chat)}) : tr('退出「{chatTitle}」？', {'chatTitle': chatTitle(s, chat)}),
          message: isPrivateChat(chat) ? tr('只会删除你这一侧的聊天记录。') : tr('你将退出并从列表中移除它。'),
          ok: tr('删除'),
          destructive: true,
        );
        if (!ok) return;
        s.addon?.onRemoving(chatId);
        dustChatOnRemoval(chatId);
        if (isPrivateChat(chat)) {
          await s.send('deleteChatHistory', {'chat_id': chatId, 'remove_from_chat_list': true, 'revoke': false});
        } else {
          await s.send('leaveChat', {'chat_id': chatId});
          s.post('deleteChatHistory', {'chat_id': chatId, 'remove_from_chat_list': true, 'revoke': false});
        }
    }
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
  }
}

Widget _item(BuildContext context, IconData icon, String label, String value, {bool destructive = false}) {
  final color = destructive ? Theme.of(context).colorScheme.error : null;
  return ListTile(
    leading: Icon(icon, color: color),
    title: Text(label, style: TextStyle(color: color)),
    onTap: () => Navigator.pop(context, value),
  );
}

/// Mutes a chat for [seconds] (forever by default), or unmutes it.
Future<void> setChatMuted(Session s, Json chat, bool mute, {int seconds = 2147483647}) {
  final current = Map<String, dynamic>.from(chat.o('notification_settings') ?? const <String, dynamic>{});
  current['@type'] = 'chatNotificationSettings';
  current['use_default_mute_for'] = false;
  current['mute_for'] = mute ? seconds : 0;
  return s.send('setChatNotificationSettings', {'chat_id': chat.i('id'), 'notification_settings': current});
}

/// Lets the user pick how long to mute a chat for; unmutes directly if it is muted.
Future<void> toggleMuteWithPicker(BuildContext context, Session s, Json chat) async {
  try {
    if (isChatMuted(s, chat)) {
      await setChatMuted(s, chat, false);
      return;
    }
    final options = <(String, int)>[(tr('1 小时'), 3600), (tr('8 小时'), 8 * 3600), (tr('2 天'), 2 * 86400), (tr('一直静音'), 2147483647)];
    final seconds = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(tr('静音「{chatTitle}」', {'chatTitle': chatTitle(s, chat)}), maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            for (final (label, value) in options)
              ListTile(leading: const Icon(Icons.volume_off_outlined), title: Text(label), onTap: () => Navigator.pop(context, value)),
          ],
        ),
      ),
    );
    if (seconds == null) return;
    await setChatMuted(s, chat, true, seconds: seconds);
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
  }
}
