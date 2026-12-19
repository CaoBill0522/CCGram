import 'dart:io';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app.dart';
import '../../core/extras.dart';
import '../../core/calls.dart';
import '../../core/chat_wallpaper_image.dart';
import '../../core/content_restrictions.dart';
import '../../core/format.dart';
import '../../core/media_probe.dart';
import '../../core/photo_camera.dart';
import '../../core/protected_content.dart';
import '../../core/session.dart';
import '../../core/settings.dart';
import '../../core/stores.dart';
import '../../td/td_json.dart';
import '../ai/ai_consent.dart';
import '../ai/ai_sheets.dart';
import '../ai/transcript.dart';
import '../../core/device_location.dart';
import '../home/chat_list.dart';
import '../mini_apps/mini_apps.dart';
import '../stats/statistics_page.dart';
import '../call/group_call_page.dart';
import 'chat_theme.dart';
import 'message_read.dart';
import 'saved_messages_page.dart';
import '../home/folder_links.dart';
import '../widgets/dust.dart';
import '../widgets/formatted_text.dart';
import '../widgets/glass.dart';
import '../widgets/keyboard_drag.dart';
import '../widgets/motion.dart';
import '../widgets/td_widgets.dart';
import 'chat_controller.dart';
import 'report.dart';
import 'chat_info_page.dart';
import 'forum_topics_page.dart';
import 'jump_button.dart';
import 'markdown_editor_page.dart';
import 'media_viewer.dart';
import 'message_bubble.dart';
import 'attach_pages.dart';
import 'bottom_inset.dart';
import 'gif_panel.dart';
import 'group_manage.dart';
import 'inline_bots.dart';
import 'message_effects.dart';
import 'message_menu.dart';
import 'photo_camera_sheet.dart';
import 'photo_panel.dart';
import 'reply_keyboard.dart';
import 'scheduled.dart';
import 'stars.dart';
import 'video_note_recorder.dart';
import 'secret_chat_pages.dart';
import 'sticker_panel.dart';
import 'sticker_sets.dart';
import 'swipe_reply.dart';
import 'voice_recorder.dart';
import '../widgets/custom_emoji.dart';
import '../widgets/design.dart';
import '../../l10n/l10n.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({super.key, required this.session, required this.chatId, this.focusMessageId, this.thread, this.text, @visibleForTesting this.draft});

  final Session session;
  final int chatId;
  final int? focusMessageId;

  /// A channel post's comments: the page shows that thread of [chatId] (the
  /// channel's discussion group) instead of the whole chat.
  final MessageThread? thread;

  /// Photos already waiting to go out with the next message; the page keeps its
  /// own otherwise. Tests use it, having no photo library to pick from.
  final MediaDraft? draft;

  /// Text to start the message box with ("@bot query" from an inline button).
  final String? text;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  late final ChatController _c = ChatController(widget.session, widget.chatId, thread: widget.thread);
  final _itemScroll = ItemScrollController();
  final _positions = ItemPositionsListener.create();
  final _input = TextEditingController();
  final _focus = FocusNode();

  Json? _replyTo;
  Json? _editing;
  bool _showJump = false;

  /// Space between the newest message and the input bar.
  static const _bottomGap = 6.0;

  /// The list's padding at the bottom: the input bar floating over it, and the gap.
  double _listBottom = _bottomGap;

  /// And at the top: the header and what is pinned under it.
  double _listTop = 0;

  /// Each change of [_listBottom], for the list to move its messages by: they
  /// ride on the input bar as the keyboard comes and goes.
  final _inset = BottomInset();

  /// Whether the list has been looked at once since the chat opened, to close a
  /// gap left under its newest message.
  bool _placed = false;

  /// The message list, to read its height when scrolling to the bottom. Measured
  /// then rather than on every layout: watching the height would rebuild every
  /// message each frame the keyboard or the reply bar slides.
  final _listBox = GlobalKey();

  /// Each message's item as last built, handed out again while nothing it shows
  /// has changed. The list rebuilds all its items whenever its height changes
  /// (each frame the keyboard or the reply bar slides) and whenever this page
  /// does (each key typed); a widget handed out again unchanged costs nothing.
  final Map<int, Widget> _items = {};
  Object? _itemsFor;

  /// Goes up whenever the messages or the settings change: the items are drawn anew.
  int _itemsVersion = 0;
  void _dropItems() => _itemsVersion++;

  /// The keyboard's height as the input bar last made room for it.
  double _keyboard = 0;

  /// Whether this page is the one on top, and the opening of whatever came over
  /// it, during which its layout holds still.
  bool _onTop = true;
  Animation<double>? _covering;

  /// A long scroll is under way: photos don't fly to or from the viewer then.
  bool _scrollingFar = false;

  /// Whether the input already had focus when a tap on it began.
  bool _tapFromFocused = false;
  bool _sending = false;

  /// The panel shown in the keyboard's place, if any: voice, photos, stickers, "more",
  /// or a bot's keyboard.
  _Panel? _panel;

  /// The message whose keyboard (or forced reply) the chat has, if any.
  Json? _markupMessage;
  int _markupId = 0;

  /// Photos and videos picked to go out with the next message, text and all.
  late final MediaDraft _draft = widget.draft ?? MediaDraft();

  /// The tallest the keyboard has been: the panel takes the same room.
  double _keyboardFull = 0;

  /// Members offered while the user is typing `@na…` in a group.
  List<Json> _mentionResults = [];

  /// An inline bot asked from the input (`@bot query`), and its answers.
  late final InlineBotQuery _inline = InlineBotQuery(_s, widget.chatId);

  /// Commands offered while the user is typing `/…`.
  List<BotCommand> _commandResults = [];
  int _mentionLookup = 0;

  /// Mentions of people without a username: the text put in the input -> user id.
  final Map<String, int> _nameMentions = {};

  /// Custom emoji put in the text (Premium): the plain emoji in the field, and
  /// the custom one it stands for.
  final List<(String, int)> _customEmoji = [];

  /// Ids of the messages ticked in multi-select mode.
  final Set<int> _selected = {};
  bool get _selecting => _selected.isNotEmpty;
  List<String> _suggestions = [];
  bool _suggesting = false;
  DateTime _lastTyping = DateTime.fromMillisecondsSinceEpoch(0);

  Session get _s => widget.session;

  /// Showing the comments under a channel post.
  bool get _comments => widget.thread != null && !widget.thread!.isTopic && !widget.thread!.isSaved;

  /// A part of Saved Messages that holds what was saved from another chat:
  /// nothing is sent into it.
  bool get _savedFromElsewhere => (widget.thread?.isSaved ?? false) && !widget.thread!.isMyNotes;

  /// Showing one topic of a group split into topics.
  MessageThread? get _topic => (widget.thread?.isTopic ?? false) ? widget.thread : null;

  /// Whether AI features show here: switched on, and never in secret chats, whose
  /// text must not go to an outside service.
  bool get _aiHere => App.ai.enabled && !_isSecret;

  bool get _isSecret {
    final chat = _s.chats[widget.chatId];
    return chat != null && isSecretChat(chat);
  }

  @override
  void initState() {
    super.initState();
    final draft = (widget.thread == null ? _s.chats[widget.chatId]?.o('draft_message') : widget.thread!.draft)?.o('content');
    if (draft?.type == 'draftMessageContentText') _input.text = draft!.o('text')?.s('text') ?? '';
    if (widget.text != null) {
      _input.text = widget.text!;
      // Asks the inline bot once the page is up.
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _onInputChanged() : null);
    }
    _s.openChatIds.add(widget.chatId);
    _positions.itemPositions.addListener(_onPositions);
    _input.addListener(_onInputChanged);
    _focus.addListener(_onFocusChanged);
    _c.addListener(_dropItems);
    App.settings.addListener(_dropItems);
    _c.open(focusMessageId: widget.focusMessageId).then((_) {
      final focus = widget.focusMessageId;
      if (focus != null && mounted) {
        if (_c.indexOf(focus) >= 0) {
          _c.flash(focus);
        } else {
          showSnack(context, tr('找不到这条消息，可能已被删除'));
        }
      }
    });
    _loadFullInfo();
    _s.chats.chatListenable(widget.chatId).addListener(_syncMarkup);
    _syncMarkup(initial: true);
  }

  /// Follows the chat's bot keyboard: fetches its message, shows a new keyboard
  /// in the phone keyboard's place, and answers a forced reply.
  Future<void> _syncMarkup({bool initial = false}) async {
    final chat = _s.chats[widget.chatId];
    final id = chat?.i('reply_markup_message_id') ?? 0;
    if (id == _markupId) return;
    _markupId = id;
    Json? message;
    if (id != 0) {
      final given = chat?.o('ccgram_reply_markup');
      if (given != null && given.i('id') == id) {
        message = given;
      } else {
        try {
          message = await _s.send('getMessage', {'chat_id': widget.chatId, 'message_id': id});
        } catch (_) {}
      }
      if (!mounted || _markupId != id) return;
    }
    final keyboard = replyKeyboardOf(message);
    setState(() {
      _markupMessage = message;
      if (keyboard == null && _panel == _Panel.botKeyboard) _panel = null;
      final idle = !_focus.hasFocus && _panel == null && _input.text.isEmpty && _editing == null && widget.thread == null;
      if (keyboard != null && idle) _panel = _Panel.botKeyboard;
      if (!initial && message?.o('reply_markup')?.type == 'replyMarkupForceReply' && _replyTo == null && _editing == null) _replyTo = message;
    });
  }

  /// What the bot's keyboard (or forced reply) puts in the empty message box.
  String? get _markupHint {
    final hint = _markupMessage?.o('reply_markup')?.s('input_field_placeholder') ?? '';
    return hint.isEmpty ? null : hint;
  }

  /// A button of the bot's keyboard pressed.
  Future<void> _pressKeyboardButton(Json button) async {
    final message = _markupMessage;
    final markup = replyKeyboardOf(message);
    if (message == null || markup == null) return;
    final chat = _s.chats[widget.chatId];
    final bot = senderIdOf(message.o('sender_id'));
    // In a group the answer goes to the bot's message.
    final replyId = chat != null && isPrivateChat(chat) ? _replyTo?.i('id') : message.i('id');
    final type = button.o('type');
    if (markup.b('one_time')) _closePanel();
    Future<void> send(Future<void> Function(int? replyToId) action) async {
      try {
        await action(replyId);
        if (!mounted) return;
        if (_replyTo != null) setState(() => _replyTo = null);
        _jumpToBottom();
      } catch (e) {
        if (mounted) showSnack(context, describeError(e));
      }
    }

    final source = {'@type': 'keyboardButtonSourceMessage', 'chat_id': widget.chatId, 'message_id': message.i('id')};
    final botName = userDisplayName(_s.users.users[bot]);
    switch (type?.type) {
      case 'keyboardButtonTypeText':
        await send((reply) => _c.sendText(button.s('text'), replyToId: reply));
      case 'keyboardButtonTypeRequestPhoneNumber':
        final me = _s.users.myUser;
        if (me == null || !await confirm(context, tr('把手机号发给 {bot}？', {'bot': botName}), message: tr('会发出一张写着你手机号码的名片。'), ok: tr('发送'))) return;
        await send((reply) => _c.sendContact(me, replyToId: reply));
      case 'keyboardButtonTypeRequestLocation':
        if (!await confirm(context, tr('把位置发给 {bot}？', {'bot': botName}), message: tr('会发出你现在所在的位置。'), ok: tr('发送'))) return;
        try {
          final location = await DeviceLocation.current();
          await send((reply) => _c.sendLocation(location, replyToId: reply));
        } on LocationUnavailable catch (e) {
          if (mounted) showSnack(context, e.problem == LocationProblem.denied ? tr('没有定位权限，请在系统设置里允许 CCGram 使用位置') : tr('暂时拿不到位置，稍后再试'));
        }
      case 'keyboardButtonTypeRequestPoll':
        final poll = await Navigator.push<Json>(context, MaterialPageRoute(builder: (_) => PollComposerPage(channel: chat != null && isChannelChat(chat))));
        if (poll == null || !mounted) return;
        await send((reply) => _c.sendContent(poll, replyToId: reply));
      case 'keyboardButtonTypeRequestUsers':
        final picked = await Navigator.push<List<int>>(
          context,
          MaterialPageRoute(
            builder: (_) => UserPickerPage(session: _s, title: button.s('text')),
          ),
        );
        if (picked == null || picked.isEmpty || !mounted) return;
        final max = type!.i('max_quantity');
        try {
          await _s.send('shareUsersWithBot', {
            'source': source,
            'button_id': type.i('id'),
            'shared_user_ids': max > 0 ? picked.take(max).toList() : picked,
            'only_check': false,
          });
        } catch (e) {
          if (mounted) showSnack(context, describeError(e));
        }
      case 'keyboardButtonTypeRequestChat':
        final channel = type!.b('chat_is_channel');
        final picked = await Navigator.push<int>(
          context,
          MaterialPageRoute(
            builder: (_) => ChatPickerPage(
              session: _s,
              title: button.s('text'),
              filter: (c) =>
                  channel ? isChannelChat(c) : (c.o('type')?.type == 'chatTypeBasicGroup' || (c.o('type')?.type == 'chatTypeSupergroup' && !isChannelChat(c))),
            ),
          ),
        );
        if (picked == null || !mounted) return;
        try {
          await _s.send('shareChatWithBot', {'source': source, 'button_id': type.i('id'), 'shared_chat_id': picked, 'only_check': false});
        } catch (e) {
          if (mounted) showSnack(context, describeError(e));
        }
      case 'keyboardButtonTypeWebApp':
        await openMiniApp(
          context,
          _s,
          botId: bot,
          source: MiniAppSource.keyboardButton,
          chatId: widget.chatId,
          url: type!.s('url'),
          buttonText: button.s('text'),
          onInlineQuery: _putInInput,
          onLink: _openUrl,
        );
      default:
        showSnack(context, tr('这个按钮请在官方 Telegram 应用里使用'));
    }
  }

  /// The bot's menu button, which opens its Mini App (TDLib's `botMenuButton`).
  Json? get _menuButton {
    final chat = _c.chat;
    if (chat == null || !isBotChat(_s, chat)) return null;
    final b = _s.users.userFull[privateUserId(chat)]?.o('bot_info')?.o('menu_button');
    return b != null && b.s('url').isNotEmpty ? b : null;
  }

  Future<void> _openMenuButton() async {
    final b = _menuButton;
    final chat = _c.chat;
    if (b == null || chat == null) return;
    final url = b.s('url');
    if (await openMiniAppLink(context, _s, url, chatId: widget.chatId, onInlineQuery: _putInInput, onLink: _openUrl) || !mounted) return;
    await openMiniApp(
      context,
      _s,
      botId: privateUserId(chat),
      source: MiniAppSource.menuButton,
      chatId: widget.chatId,
      url: url,
      replyToId: _replyTo?.i('id') ?? 0,
      onInlineQuery: _putInInput,
      onLink: _openUrl,
    );
  }

  /// Puts [text] ("@bot query") in the message box, where the inline bot answers.
  void _putInInput(String text) {
    _input.text = text;
    _input.selection = TextSelection.collapsed(offset: text.length);
    _focus.requestFocus();
  }

  /// A Mini App of the attachment menu, opened in this chat.
  Future<void> _openAttachBot(Json bot) => openMiniApp(
    context,
    _s,
    botId: bot.i('bot_user_id'),
    source: MiniAppSource.attachMenu,
    chatId: widget.chatId,
    replyToId: _replyTo?.i('id') ?? 0,
    onInlineQuery: _putInInput,
    onLink: _openUrl,
  );

  void _loadFullInfo() {
    final type = _s.chats[widget.chatId]?.o('type');
    switch (type?.type) {
      case 'chatTypeSupergroup':
        _s.users.loadSupergroupFull(type!.i('supergroup_id')).then((_) => mounted ? setState(() {}) : null);
      case 'chatTypeBasicGroup':
        _s.users.loadBasicGroupFull(type!.i('basic_group_id')).then((_) => mounted ? setState(() {}) : null);
      case 'chatTypePrivate':
        // A bot's commands.
        if (isBotChat(_s, _s.chats[widget.chatId]!)) _s.users.loadUserFull(type!.i('user_id')).then((_) => mounted ? setState(() {}) : null);
    }
  }

  @override
  void dispose() {
    _rememberKeyboard();
    _s.chats.chatListenable(widget.chatId).removeListener(_syncMarkup);
    _s.openChatIds.remove(widget.chatId);
    if (_editing == null) _c.saveDraft(_input.text, replyToId: _replyTo?.i('id'));
    _positions.itemPositions.removeListener(_onPositions);
    _covering?.removeStatusListener(_onCoverStatus);
    App.settings.removeListener(_dropItems);
    _c.removeListener(_dropItems);
    _c.dispose();
    _inline.dispose();
    if (widget.draft == null) _draft.dispose();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final onTop = ModalRoute.isCurrentOf(context) ?? true;
    if (_onTop && !onTop) {
      // Something (a photo, the chat's info, a sheet) is opening over this page:
      // hold still for exactly as long as it takes to open.
      final cover = App.pushes.last;
      final opening = cover is TransitionRoute ? cover.animation : null;
      if (opening != null && opening.isAnimating) {
        _covering?.removeStatusListener(_onCoverStatus);
        _covering = opening..addStatusListener(_onCoverStatus);
      }
    }
    _onTop = onTop;
  }

  void _onCoverStatus(AnimationStatus status) {
    if (status.isAnimating) return;
    _covering?.removeStatusListener(_onCoverStatus);
    _covering = null;
    if (mounted) setState(() {});
  }

  /// Room to leave for the keyboard. While a page opens on top, the chat holds
  /// still: the keyboard going away underneath would otherwise move every message
  /// during the transition, and a photo flying out of its bubble would leave from
  /// where the bubble no longer is. It catches up once the new page has opened.
  double _keyboardHeight(double live) {
    if (live > _keyboardFull) _keyboardFull = live;
    return _covering != null ? _keyboard : _keyboard = live;
  }

  /// The keyboard coming up takes the panel's place.
  void _onFocusChanged() {
    if (_focus.hasFocus && _panel != null) setState(() => _panel = null);
  }

  void _closePanel() {
    if (_panel != null) setState(() => _panel = null);
  }

  void _onPositions() {
    final positions = _positions.itemPositions.value;
    if (positions.isEmpty) return;
    var minIndex = 1 << 30, maxIndex = 0;
    for (final p in positions) {
      if (p.index < minIndex) minIndex = p.index;
      if (p.index > maxIndex) maxIndex = p.index;
    }
    if (maxIndex >= _c.messages.length - 10) _c.loadOlder();
    if (minIndex < 8 && _c.hasNewer && !_c.loadingNewer) _loadNewer();
    final show = minIndex > 3 || _c.hasNewer;
    if (show != _showJump) setState(() => _showJump = show);
    if (!_placed) {
      _placed = true;
      // Opened at the first unread message with only a few after it: they would
      // hang in the middle of the screen, over a gap. The newest goes down to
      // the input bar instead, as in a chat with nothing unread.
      final newest = _newest;
      if (newest != null && !_c.hasNewer && newest.itemLeadingEdge > _bottomAlignment + 0.001) _itemScroll.jumpTo(index: 0, alignment: 0);
    }
  }

  /// Where the newest message is in the list, if it has been laid out.
  ItemPosition? get _newest {
    for (final p in _positions.itemPositions.value) {
      if (p.index == 0) return p;
    }
    return null;
  }

  /// Newer messages go in front of the list, which shifts every index. Re-anchor on the
  /// item that was at the bottom so the content does not jump.
  Future<void> _loadNewer() async {
    final added = await _c.loadNewer();
    if (added == 0 || !mounted || !_itemScroll.isAttached) return;
    final positions = _positions.itemPositions.value;
    if (positions.isEmpty) return;
    final anchor = positions.reduce((a, b) => a.index < b.index ? a : b);
    _itemScroll.jumpTo(index: anchor.index + added, alignment: anchor.itemLeadingEdge);
  }

  static final _mentionToken = RegExp(r'(?:^|\s)@([^\s@]{0,32})$');

  /// The `@…` word the cursor is at the end of, or null.
  String? _mentionQueryAtCursor() {
    final sel = _input.selection;
    if (!sel.isValid || !sel.isCollapsed) return null;
    return _mentionToken.firstMatch(_input.text.substring(0, sel.start))?.group(1);
  }

  Future<void> _updateMentions() async {
    final chat = _c.chat;
    final query = chat != null && isGroupChat(chat) && _editing == null ? _mentionQueryAtCursor() : null;
    final lookup = ++_mentionLookup;
    if (query == null) {
      if (_mentionResults.isNotEmpty) setState(() => _mentionResults = []);
      return;
    }
    try {
      final r = await _s.send('searchChatMembers', {'chat_id': widget.chatId, 'query': query, 'limit': 8});
      if (lookup != _mentionLookup || !mounted) return;
      setState(() {
        _mentionResults = [
          for (final m in r.l('members'))
            if (m.o('member_id')?.type == 'messageSenderUser' && m.o('member_id')!.i('user_id') != _s.users.myId) m,
        ];
      });
    } catch (_) {
      // No suggestions is fine.
    }
  }

  /// Swaps the photo or video of [m] (sent by this account) for one picked
  /// from the library; the caption stays.
  Future<void> _replaceMedia(Json m) async {
    final file = await ImagePicker().pickMedia(imageQuality: 92);
    if (file == null || !mounted) return;
    final video = (file.mimeType ?? '').startsWith('video') || RegExp(r'\.(mp4|mov|m4v)$').hasMatch(file.path.toLowerCase());
    final kind = video ? 'video' : 'photo';
    final content = m.o('content');
    final caption = content?.o('caption');
    try {
      await _s.send('editMessageMedia', {
        'chat_id': widget.chatId,
        'message_id': m.i('id'),
        'input_message_content': _c.mediaContent(file.path, kind: kind, caption: caption, info: await probeMedia(file.path, kind)),
      });
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  /// Puts custom emoji [sticker] in the text where the cursor is.
  void _insertCustomEmoji(Json sticker) {
    final emoji = sticker.s('emoji');
    final id = sticker.o('full_type')?.i('custom_emoji_id') ?? 0;
    if (emoji.isEmpty || id == 0) return;
    final value = _input.value;
    final at = value.selection.isValid ? value.selection.start : value.text.length;
    final end = value.selection.isValid ? value.selection.end : at;
    final text = value.text.replaceRange(at, end, emoji);
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: at + emoji.length),
    );
    _customEmoji.add((emoji, id));
    setState(() {});
  }

  void _insertMention(int userId) {
    final user = _s.users.users[userId];
    final username = usernameOf(user);
    final label = username != null ? '@$username' : '@${userDisplayName(user).split(' ').first}';
    if (username == null) _nameMentions[label] = userId;
    final cursor = _input.selection.start;
    final before = _input.text.substring(0, cursor);
    final at = before.lastIndexOf('@');
    if (at < 0) return;
    final text = '${before.substring(0, at)}$label ${_input.text.substring(cursor)}';
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: at + label.length + 1),
    );
    setState(() => _mentionResults = []);
  }

  void _onInputChanged() {
    // The bottom bar follows the text on its own; nothing else on the page does.
    _updateMentions();
    // Inline bots are asked through Telegram, which secret chats keep out.
    if (_editing == null && !_isSecret) {
      _inline.onText(_input.text);
    } else {
      _inline.clear();
    }
    _updateCommands();
    if (_input.text.isEmpty || _editing != null) return;
    final now = DateTime.now();
    if (now.difference(_lastTyping) > const Duration(seconds: 4)) {
      _lastTyping = now;
      _c.sendTyping();
    }
  }

  void _updateCommands() {
    final text = _input.text;
    final chat = _c.chat;
    final typing = _editing == null && chat != null && RegExp(r'^/[A-Za-z0-9_]*$').hasMatch(text);
    final found = !typing
        ? const <BotCommand>[]
        : [
            for (final c in botCommandsIn(_s, chat))
              if (c.command.toLowerCase().startsWith(text.substring(1).toLowerCase())) c,
          ];
    // Quick replies (Telegram Business), in private chats with people.
    final replies = typing && _canUseQuickReplies ? _s.quickReplies.matching(text.substring(1)) : const <Json>[];
    if (typing && _canUseQuickReplies) _s.quickReplies.load();
    if (found.isEmpty && _commandResults.isEmpty && replies.isEmpty && _quickReplyResults.isEmpty) return;
    setState(() {
      _commandResults = found;
      _quickReplyResults = replies;
    });
  }

  List<Json> _quickReplyResults = const [];

  bool get _canUseQuickReplies {
    final chat = _c.chat;
    return chat != null &&
        widget.thread == null &&
        chat.o('type')?.type == 'chatTypePrivate' &&
        !isSavedMessages(_s, chat) &&
        !isBotChat(_s, chat) &&
        (_s.users.myUser?.b('is_premium') ?? false);
  }

  /// Sends quick reply [shortcut]'s messages here.
  Future<void> _sendQuickReply(Json shortcut) async {
    _input.clear();
    setState(() => _quickReplyResults = const []);
    try {
      await _s.send('sendQuickReplyShortcutMessages', {'chat_id': widget.chatId, 'shortcut_id': shortcut.i('id'), 'sending_id': 0});
      _jumpToBottom();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  /// Sends a bot command picked from the list.
  Future<void> _sendCommand(BotCommand c) async {
    final chat = _c.chat;
    if (chat == null) return;
    _input.text = commandText(_s, chat, c);
    setState(() => _commandResults = []);
    await _send();
  }

  Future<void> _openCommands() async {
    final chat = _c.chat;
    if (chat == null) return;
    final c = await showBotCommands(context, _s, botCommandsIn(_s, chat));
    if (c != null && mounted) await _sendCommand(c);
  }

  /// Sends what an inline bot answered; the query goes from the input.
  Future<void> _sendInline(InlinePick pick) async {
    final replyId = _replyTo?.i('id');
    try {
      await _c.sendInlineResult(pick.queryId, pick.result.s('id'), replyToId: replyId);
      if (!mounted) return;
      _input.clear();
      _inline.clear();
      setState(() => _replyTo = null);
      _jumpToBottom();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  /// The inline bot's button over its answers: a chat with the bot, started
  /// with what the bot asked for (to sign in, to set something up…).
  Future<void> _openInlineButton(Json button) async {
    final bot = _inline.botId;
    if (button.o('type')?.type == 'inlineQueryResultsButtonTypeWebApp') {
      await openMiniApp(
        context,
        _s,
        botId: bot,
        source: MiniAppSource.inlineResults,
        chatId: widget.chatId,
        url: button.o('type')!.s('url'),
        onInlineQuery: _putInInput,
        onLink: _openUrl,
      );
      return;
    }
    try {
      final chat = await _s.send('createPrivateChat', {'user_id': bot, 'force': false});
      await _s.send('sendBotStartMessage', {'bot_user_id': bot, 'chat_id': chat.i('id'), 'parameter': button.o('type')?.s('parameter') ?? ''});
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatPage(session: _s, chatId: chat.i('id')),
        ),
      );
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _jumpTo(int messageId) async {
    final wasLoaded = _c.indexOf(messageId) >= 0;
    final ok = await _c.showMessage(messageId);
    if (!mounted) return;
    final index = _c.indexOf(messageId);
    if (!ok || index < 0) {
      showSnack(context, tr('找不到这条消息，可能已被删除'));
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (!_itemScroll.isAttached) return;
    if (wasLoaded) {
      _scrollTo(index, _jumpAlignment, const Duration(milliseconds: 280));
    } else {
      // The window was replaced; animating across unrelated content would look wrong.
      _itemScroll.jumpTo(index: index, alignment: _jumpAlignment);
    }
    _c.flash(messageId);
  }

  /// A message sent now shows at the bottom; one sent later waits in the
  /// scheduled list, which says so.
  void _afterSent(SendWhen when) {
    if (!when.scheduled) {
      _jumpToBottom();
      return;
    }
    final text = when.at != null ? tr('已定时，{time} 发送', {'time': formatSendTime(when.at!)}) : tr('已定时，对方上线时发送');
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(
      SnackBar(
        content: Text(text),
        behavior: SnackBarBehavior.floating,
        // With an action it would otherwise stay until dismissed.
        persist: false,
        duration: snackDuration(text),
        action: SnackBarAction(label: tr('查看'), onPressed: _openScheduled),
      ),
    );
  }

  void _openScheduled() {
    // The note that one was scheduled has done its job.
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ScheduledMessagesPage(session: _s, chatId: widget.chatId),
      ),
    );
  }

  /// Whether Telegram can hold a message here until the other side is online:
  /// in a one-to-one chat with someone whose last seen is shown.
  bool get _canWaitForOnline {
    final chat = _s.chats[widget.chatId];
    if (chat == null || _isSecret || isSavedMessages(_s, chat) || isBotChat(_s, chat)) return false;
    final status = _s.users.users[privateUserId(chat)]?.o('status')?.type;
    return status == 'userStatusOnline' || status == 'userStatusOffline';
  }

  /// Message effects (消息特效) go only with messages in private chats.
  bool get _canSendEffects {
    final chat = _s.chats[widget.chatId];
    return chat != null &&
        App.settings.shows(Tidied.effects) &&
        widget.thread == null &&
        chat.o('type')?.type == 'chatTypePrivate' &&
        !isSavedMessages(_s, chat) &&
        _s.effects.hasAny;
  }

  Future<void> _jumpToBottom() async {
    if (_c.hasNewer) {
      await _c.jumpToLatest();
      if (!mounted) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (_itemScroll.isAttached && _c.messages.isNotEmpty) _itemScroll.jumpTo(index: 0, alignment: 0);
      return;
    }
    if (!_itemScroll.isAttached) return;
    // Position the list on the newest message first: where it is now if it
    // shows, half a screen above its place if it is further away. Lined up on
    // that message, the list keeps it right above the input bar however the
    // room under it changes on the way (the keyboard coming up, the reply bar
    // going), and the scroll ends there.
    final to = _bottomAlignment;
    final newest = _newest;
    _itemScroll.jumpTo(index: 0, alignment: newest != null ? newest.itemLeadingEdge - to : -0.5);
    if (newest == null) {
      // Let the list lay itself out there: the scroll starts from what shows.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_itemScroll.isAttached) return;
    }
    _scrollTo(0, to, const Duration(milliseconds: 250));
  }

  /// Scrolls the list to [index]. Going far, the list draws its items twice for a
  /// moment, so a photo would be there twice under the same hero tag: photos do
  /// not fly to or from the viewer until it is done.
  Future<void> _scrollTo(int index, double alignment, Duration duration) async {
    setState(() => _scrollingFar = true);
    try {
      await _itemScroll.scrollTo(index: index, alignment: alignment, duration: duration, curve: Curves.easeOut);
    } finally {
      if (mounted) setState(() => _scrollingFar = false);
    }
  }

  /// Where the newest message's lower edge goes when scrolling to the bottom: the
  /// list lines up items by that edge, so aiming at the very bottom would tuck the
  /// gap under the message out of sight, leaving room to pull the list up further.
  double get _bottomAlignment {
    // Read from the render box: BuildContext.size refuses (in debug builds) while
    // the list waits to be laid out again, as it does right after a message arrives.
    final box = _listBox.currentContext?.findRenderObject();
    final height = box is RenderBox && box.hasSize ? box.size.height : 0.0;
    return height > 0 ? _listBottom / height : 0;
  }

  /// Where a message jumped to goes: a third of the way up what shows of the
  /// list, between the input bar (and the keyboard under it) and the header.
  double get _jumpAlignment {
    final box = _listBox.currentContext?.findRenderObject();
    final height = box is RenderBox && box.hasSize ? box.size.height : 0.0;
    final shown = height - _listBottom - _listTop;
    return height > 0 && shown > 0 ? (_listBottom + shown * 0.3) / height : 0.35;
  }

  // ---------- Sending ----------

  Future<void> _send({SendWhen when = SendWhen.now}) async {
    if (_editing == null && _draft.isNotEmpty) return _sendDraft(when: when);
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    final editing = _editing;
    final replyId = _replyTo?.i('id');
    setState(() => _sending = true);
    try {
      if (editing != null) {
        await _c.editText(editing.i('id'), text);
      } else {
        await _c.sendText(text, replyToId: replyId, mentions: Map.of(_nameMentions), customEmoji: List.of(_customEmoji), when: when);
      }
      _input.clear();
      _nameMentions.clear();
      _customEmoji.clear();
      setState(() {
        _editing = null;
        _replyTo = null;
        _suggestions = [];
      });
      if (editing == null) _afterSent(when);
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Sends what the user picks: a 'camera' photo, or a 'file'.
  Future<void> _attach(String choice) async {
    // The keyboard goes away for good; otherwise it comes back up as the picker
    // closes, over what was just sent.
    _focus.unfocus();
    _closePanel();
    try {
      final items = <PickedMedia>[];
      if (choice == 'camera') {
        if (PhotoCamera.inApp) {
          // In a card over the chat, not the system's full-screen camera.
          final path = await showPhotoCamera(context);
          if (path != null) items.add((path, 'photo'));
        } else {
          final f = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 92);
          if (f != null) items.add((f.path, 'photo'));
        }
      } else {
        for (final f in await FilePicker.pickFiles()) {
          if (f.path != null) items.add((f.path!, 'document'));
        }
      }
      await _sendFiles(items);
    } catch (e) {
      if (mounted) showSnack(context, tr('无法发送：{describeError}', {'describeError': describeError(e)}));
    }
  }

  /// "全部相册": what is picked in the system's photo picker joins the draft, like
  /// photos tapped in the panel.
  Future<void> _browsePhotos() async {
    try {
      // A quality setting makes the picker hand over JPEGs instead of HEIC, which
      // Telegram does not accept as a photo.
      final files = await ImagePicker().pickMultipleMedia(imageQuality: 92);
      _draft.addFiles([
        for (final f in files)
          (f.path, (f.mimeType ?? '').startsWith('video') || RegExp(r'\.(mp4|mov|m4v)$').hasMatch(f.path.toLowerCase()) ? 'video' : 'photo'),
      ]);
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  /// 图文混排: the photos picked, with the text typed (if any) under them, as one message.
  Future<void> _sendDraft({SendWhen when = SendWhen.now}) async {
    if (_sending || _draft.isEmpty) return;
    setState(() => _sending = true);
    try {
      final (items, missing) = await _draft.resolve();
      if (!mounted) return;
      if (missing > 0) {
        showSnack(context, items.isEmpty ? tr('读取不到选中的照片，可能还在 iCloud 上没有下载') : tr('有 {missing} 项读取不到，已跳过', {'missing': missing}));
      }
      if (items.isNotEmpty && await _sendFiles(items, when: when)) _draft.clear();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Sends files together (as an album where they fit), with the text in the
  /// input as the caption, formatted as a text message would be. Text longer
  /// than a caption may be follows as a message of its own. True once they are
  /// on their way.
  Future<bool> _sendFiles(List<PickedMedia> items, {SendWhen when = SendWhen.now}) async {
    if (items.isEmpty) return false;
    final text = _input.text.trim();
    final mentions = Map.of(_nameMentions);
    final emoji = List.of(_customEmoji);
    final replyId = _replyTo?.i('id');
    try {
      final apart = text.length > await _captionLimit();
      final caption = text.isEmpty || apart ? null : await _c.formatText(text, mentions: mentions, customEmoji: emoji);
      final contents = <Json>[];
      for (var i = 0; i < items.length; i++) {
        final (path, kind) = items[i];
        contents.add(_c.mediaContent(path, kind: kind, caption: i == 0 ? caption : null, info: await probeMedia(path, kind)));
      }
      await _c.sendMedia(contents, replyToId: replyId, when: when);
      if (apart) await _c.sendText(text, mentions: mentions, customEmoji: emoji, when: when);
      if (!mounted) return true;
      if (text.isNotEmpty) {
        _input.clear();
        _nameMentions.clear();
        _customEmoji.clear();
      }
      setState(() => _replyTo = null);
      _afterSent(when);
      return true;
    } catch (e) {
      if (mounted) showSnack(context, e is TdError ? describeError(e) : tr('无法发送：{e}', {'e': e}));
      return false;
    }
  }

  /// The longest caption Telegram takes (longer for Premium).
  Future<int> _captionLimit() async {
    try {
      final v = await _s.send('getOption', {'name': 'message_caption_length_max'});
      final n = v.i('value');
      return n > 0 ? n : 1024;
    } catch (_) {
      return 1024;
    }
  }

  /// Sends a voice message recorded in the panel, which stays open for the next one.
  Future<void> _sendVoice(VoiceRecording r) async {
    final replyId = _replyTo?.i('id');
    if (_replyTo != null) setState(() => _replyTo = null);
    try {
      await _c.sendVoice(r.path, r.duration, r.waveform, replyToId: replyId);
      if (mounted) _jumpToBottom();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _suggestReplies() async {
    if (_suggesting) return;
    if (!await ensureAiConsent(context) || !mounted) return;
    setState(() => _suggesting = true);
    try {
      final recent = _c.messages.take(30).toList().reversed.toList();
      final replies = await App.ai.smartReplies(buildTranscript(_s, recent), myName: userDisplayName(_s.users.myUser));
      if (mounted) setState(() => _suggestions = replies);
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    } finally {
      if (mounted) setState(() => _suggesting = false);
    }
  }

  // ---------- Links & profiles ----------

  Future<void> _onTextTap(TextTap tap) async {
    switch (tap) {
      case UrlTap(:final url):
        await _openUrl(url);
      case MentionTap(:final username):
        await _openUsername(username);
      case UserTap(:final userId):
        await _openUser(userId);
      case HashtagTap(:final tag):
        _openSearch(tag);
      case CommandTap(:final command):
        try {
          await _c.sendText(command);
        } catch (e) {
          if (mounted) showSnack(context, describeError(e));
        }
      case InlineQueryTap(:final text):
        _putInInput(text);
    }
  }

  /// The person a call from this chat would go to; 0 when it is not a chat with a
  /// regular user, or calls are not available.
  int get _callPeer {
    final chat = _s.chats[widget.chatId];
    if (chat == null || !CallService.instance.available) return 0;
    final userId = privateUserId(chat);
    if (userId == 0 || userId == _s.users.myId) return 0;
    return _s.users.users[userId]?.o('type')?.type == 'userTypeRegular' ? userId : 0;
  }

  Future<void> _openUrl(String raw) async {
    var url = raw.trim();
    if (!url.contains('://') && !url.startsWith('mailto:') && !url.startsWith('tel:')) url = 'https://$url';
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final telegram = uri.host == 't.me' || uri.host == 'telegram.me' || uri.host == 'telegram.dog';
    // Mini Apps (t.me/bot/app, ?startapp), and tg: links to a chat by name.
    if (uri.scheme == 'tg' || (telegram && uri.pathSegments.isNotEmpty)) {
      if (await openMiniAppLink(context, _s, uri.toString(), chatId: widget.chatId, onInlineQuery: _putInInput, onLink: _openUrl) || !mounted) return;
      if (uri.scheme == 'tg') {
        try {
          final type = await _s.send('getInternalLinkType', {'link': uri.toString()});
          if (type.type == 'internalLinkTypePublicChat') {
            await _openUsername(type.s('chat_username'));
            return;
          }
        } catch (_) {}
        if (!mounted) return;
      }
    }
    if (telegram && uri.pathSegments.isNotEmpty) {
      final seg = uri.pathSegments;
      final first = seg.first;
      final isInvite =
          first.startsWith('+') || const {'joinchat', 'addstickers', 'addemoji', 'c', 's', 'share', 'proxy', 'socks', 'addlist', 'boost', 'm'}.contains(first);
      if (first.startsWith('+') || first == 'joinchat') {
        await _openInvite(uri.toString());
        return;
      }
      if (first == 'addlist' && seg.length > 1) {
        await openFolderInviteLink(context, _s, uri.toString());
        return;
      }
      if (first == 'addstickers' && seg.length > 1) {
        final picked = await showStickerSet(context, _s, name: seg[1], pick: true);
        if (picked != null) {
          try {
            await _c.sendSticker(picked);
          } catch (e) {
            if (mounted) showSnack(context, describeError(e));
          }
        }
        return;
      }
      if (!isInvite) {
        final serverId = seg.length > 1 ? int.tryParse(seg[1]) : null;
        // TDLib message ids are server ids shifted left by 20 bits.
        await _openUsername(first, messageId: serverId == null ? null : serverId << 20);
        return;
      }
    }
    final http = uri.scheme == 'http' || uri.scheme == 'https';
    try {
      final opened = await launchUrl(uri, mode: http ? LaunchMode.inAppBrowserView : LaunchMode.externalApplication);
      if (!opened && mounted) showSnack(context, tr('无法打开链接：手机上没有能打开这类链接的应用'));
    } catch (e) {
      if (mounted) showSnack(context, tr('无法打开链接：{describeError}', {'describeError': describeError(e)}));
    }
  }

  /// Opens a t.me invite link: goes straight to the chat if this account is already
  /// in it, otherwise shows what the link leads to and offers to join.
  Future<void> _openInvite(String link) async {
    final Json info;
    try {
      info = await _s.send('checkChatInviteLink', {'invite_link': link});
    } catch (e) {
      if (mounted) showSnack(context, e is TdError && e.message.contains('INVITE_HASH') ? tr('邀请链接无效或已过期') : describeError(e));
      return;
    }
    if (!mounted) return;
    if (info.i('chat_id') != 0 && info.i('accessible_for') == 0) {
      openChat(context, _s, info.i('chat_id'));
      return;
    }
    final channel = info.o('type')?.type == 'inviteLinkChatTypeChannel';
    final request = info.b('creates_join_request');
    final join = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Avatar(session: _s, id: info.s('title').hashCode, title: info.s('title'), photo: info.o('photo'), size: 72),
            const SizedBox(height: 12),
            Text(info.s('title'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              '${channel ? tr('频道') : tr('群组')} · ${memberCountText(info.i('member_count'), channel: channel)}',
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
            if (info.s('description').isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(info.s('description'), textAlign: TextAlign.center, maxLines: 6, overflow: TextOverflow.ellipsis),
            ],
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('取消'))),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(request ? tr('申请加入') : (channel ? tr('加入频道') : tr('加入群组')))),
        ],
      ),
    );
    if (join != true || !mounted) return;
    try {
      final r = await _s.send('joinChatByInviteLink', {'invite_link': link});
      if (!mounted) return;
      switch (r.type) {
        case 'chatJoinResultSuccess':
          openChat(context, _s, r.i('chat_id'));
        case 'chatJoinResultRequestSent':
          showSnack(context, tr('已发送加入申请，等待管理员批准'));
        case 'chatJoinResultDeclined':
          showSnack(context, tr('加入申请被拒绝'));
        default:
          showSnack(context, tr('需要在官方客户端里完成验证后才能加入'));
      }
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _openUsername(String username, {int? messageId}) async {
    try {
      final chat = await _s.send('searchPublicChat', {'username': username});
      if (!mounted) return;
      if (chat.i('id') == widget.chatId) {
        if (messageId != null) _jumpTo(messageId);
        return;
      }
      openChat(context, _s, chat.i('id'), focusMessageId: messageId);
    } catch (e) {
      if (mounted) showSnack(context, tr('打不开 @{username}：{describeError}', {'username': username, 'describeError': describeError(e)}));
    }
  }

  Future<void> _openUser(int userId) async {
    try {
      final chat = await _s.send('createPrivateChat', {'user_id': userId, 'force': false});
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatInfoPage(session: _s, chatId: chat.i('id'), fromChat: chat.i('id') == widget.chatId),
        ),
      );
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  void _onSenderTap(Json sender) {
    if (sender.type == 'messageSenderUser') {
      _openUser(sender.i('user_id'));
    } else if (sender.i('chat_id') != widget.chatId) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatInfoPage(session: _s, chatId: sender.i('chat_id')),
        ),
      );
    }
  }

  Future<void> _openSearch([String query = '']) async {
    final id = await Navigator.push<int>(
      context,
      MaterialPageRoute(
        builder: (_) => ChatSearchPage(session: _s, chatId: widget.chatId, initialQuery: query, topic: _topic),
      ),
    );
    if (id != null) _jumpTo(id);
  }

  // ---------- Message menu ----------

  /// [ids] are all messages the bubble stands for (several for an album).
  Future<void> _showMenu(Json m, List<int> ids, MessageLift lift) async {
    HapticFeedback.mediumImpact();
    final id = m.i('id');
    final addon = _c.addon;
    if (addon != null && await addon.showMenu(context, m, lift)) return;
    Json props = const {};
    try {
      props = await _s.send('getMessageProperties', {'chat_id': widget.chatId, 'message_id': id});
    } catch (_) {}
    if (!mounted) return;
    final content = m.o('content') ?? const <String, dynamic>{};
    // Content not to be shown in iOS apps is not copied, saved or sent on either.
    final restricted = messageRestriction(_s, m) != null;
    final text = restricted ? '' : contentText(content);
    final failed = m.o('sending_state')?.type == 'messageSendingStateFailed';
    final mediaFile = restricted
        ? null
        : switch (content.type) {
            'messagePhoto' => pickPhotoSize(content.o('photo'), target: 100000)?.o('photo'),
            'messageVideo' => content.o('video')?.o('video'),
            'messageAnimation' => content.o('animation')?.o('animation'),
            _ => null,
          };
    final mediaPath = _s.files.pathOf(mediaFile);
    // Restricted content too: then forwarding sends a copy.
    final savable = canSave(m);
    final asCopy = forwardsAsCopy(_c.chat, m, properties: props);

    final sent = !failed && m.o('sending_state') == null;
    final gif = content.type == 'messageAnimation' && content.o('animation') != null ? GifPick(content.o('animation')!) : null;
    final (all, paid) = sent ? await _reactionsFor(m) : (const <String>[], false);
    if (!mounted) return;
    // As many as the bar holds, the star first and the rest behind a button.
    var slots = 8 - (paid ? 1 : 0);
    final more = all.length > slots;
    if (more) slots--;
    final poll = content.type == 'messagePoll' ? content.o('poll') : null;
    final action = await showMessageMenu(
      context,
      lift: lift,
      reactions: all.take(slots).toList(),
      paid: paid,
      more: more,
      items: [
        if (failed) MessageMenuItem(Icons.refresh, tr('重新发送'), 'resend'),
        if (props.b('can_be_replied')) MessageMenuItem(Icons.reply, tr('回复'), 'reply'),
        // Replying to part of the text; secret chats take no quotes.
        if (props.b('can_be_replied') && text.isNotEmpty && !_isSecret) MessageMenuItem(Icons.format_quote, tr('引用回复'), 'quote'),
        if (props.b('can_get_read_date')) MessageMenuItem(Icons.done_all, tr('已读时间'), 'read_date'),
        if (props.b('can_get_viewers')) MessageMenuItem(Icons.visibility_outlined, tr('谁读过'), 'viewers'),
        if (props.b('can_edit_media') && (content.type == 'messagePhoto' || content.type == 'messageVideo'))
          MessageMenuItem(Icons.photo_library_outlined, tr('替换图片或视频'), 'replace_media'),
        if (text.isNotEmpty && savable) MessageMenuItem(Icons.copy, tr('复制'), 'copy'),
        // Telegram's own translation sends the text to Telegram, which secret chats keep it from;
        // it translates a message Telegram has, so not one still waiting to be sent.
        if (text.isNotEmpty && !_isSecret && !restricted && sent)
          MessageMenuItem(Icons.translate, _c.translations.containsKey(id) ? tr('隐藏翻译') : tr('翻译'), 'translate'),
        if (text.isNotEmpty && _aiHere && !_c.translations.containsKey(id)) MessageMenuItem(Icons.auto_awesome_outlined, tr('AI 翻译'), 'ai_translate'),
        if ((props.b('can_be_forwarded') || asCopy) && !restricted) MessageMenuItem(Icons.shortcut, tr('转发'), 'forward'),
        if (mediaPath != null && savable) MessageMenuItem(Icons.download, tr('保存到相册'), 'save'),
        if (gif != null && gif.savable && !restricted && !_isSecret) MessageMenuItem(Icons.gif_box_outlined, tr('保存 GIF'), 'save_gif'),
        if (props.b('can_be_edited') && text.isNotEmpty && poll == null) MessageMenuItem(Icons.edit_outlined, tr('编辑'), 'edit'),
        // For a poll, "can be edited" means it can be closed.
        if (poll != null && props.b('can_be_edited') && !poll.b('is_closed')) MessageMenuItem(Icons.stop_circle_outlined, tr('结束投票'), 'stop_poll'),
        if (poll != null && !poll.b('is_closed') && poll.l('options').any((o) => o.b('is_chosen')) && poll.b('allows_revoting'))
          MessageMenuItem(Icons.undo, tr('撤回投票'), 'unvote'),
        if (props.b('can_be_pinned')) MessageMenuItem(Icons.push_pin_outlined, m.b('is_pinned') ? tr('取消置顶') : tr('置顶'), 'pin'),
        if (props.b('can_get_link')) MessageMenuItem(Icons.link, tr('复制消息链接'), 'link'),
        if (props.b('can_get_statistics')) MessageMenuItem(Icons.insights_outlined, tr('统计数据'), 'stats'),
        ...?addon?.menuItems(m),
        if (sent) MessageMenuItem(Icons.checklist, tr('多选'), 'select'),
        if (props.b('can_report_chat')) MessageMenuItem(Icons.flag_outlined, tr('举报'), 'report'),
        if (props.b('can_be_deleted_only_for_self') || props.b('can_be_deleted_for_all_users') || failed)
          MessageMenuItem(Icons.delete_outline, tr('删除'), 'delete', destructive: true),
      ],
    );
    if (action == null || !mounted) return;

    try {
      if (action.startsWith('react:')) {
        await _c.toggleReaction(m, action.substring(6));
        return;
      }
      if (addon?.onMenuAction(context, action, m) ?? false) return;
      switch (action) {
        case 'react_more':
          final chosen = {
            for (final r in m.o('interaction_info')?.o('reactions')?.l('reactions') ?? const <Json>[])
              if (r.b('is_chosen') && r.o('type')?.type == 'reactionTypeEmoji') r.o('type')!.s('emoji'),
          };
          final emoji = await showReactionPicker(context, all, chosen: chosen);
          if (emoji != null) await _c.toggleReaction(m, emoji);
        case 'react_paid':
          await showPaidReactionSheet(context, _s, m);
        case 'stop_poll':
          if (!await confirm(context, tr('结束这个投票？'), message: tr('结束后不能再投票，结果对所有人公开。'), ok: tr('结束投票'))) return;
          await _s.send('stopPoll', {'chat_id': widget.chatId, 'message_id': id, 'reply_markup': null});
        case 'unvote':
          await _s.send('setPollAnswer', {'chat_id': widget.chatId, 'message_id': id, 'option_ids': const <int>[]});
        case 'resend':
          await _s.send('resendMessages', {
            'chat_id': widget.chatId,
            'message_ids': [id],
          });
        case 'reply':
          _c.quote = null;
          setState(() {
            _replyTo = m;
            _editing = null;
          });
          _focus.requestFocus();
        case 'quote':
          final picked = await pickQuote(context, text);
          if (picked == null || !mounted) return;
          _c.quote = (messageId: id, text: picked.$1, position: picked.$2);
          setState(() {
            _replyTo = m;
            _editing = null;
          });
          _focus.requestFocus();
        case 'read_date':
          final r = await _s.send('getMessageReadDate', {'chat_id': widget.chatId, 'message_id': id});
          if (mounted) showSnack(context, readDateText(r));
        case 'viewers':
          await showMessageViewers(context, _s, widget.chatId, id);
        case 'replace_media':
          await _replaceMedia(m);
        case 'copy':
          await Clipboard.setData(ClipboardData(text: text));
          if (mounted) showSnack(context, tr('已复制'));
        case 'translate':
          await _c.translate(
            m,
            (_) async => (await _s.send('translateMessageText', {
              'chat_id': widget.chatId,
              'message_id': id,
              'to_language_code': L10n.current.code,
              'tone': '',
            })).s('text'),
          );
        case 'ai_translate':
          if (!await ensureAiConsent(context)) return;
          await _c.translate(m, App.ai.translate);
        case 'forward':
          final target = await Navigator.push<int>(
            context,
            MaterialPageRoute(
              builder: (_) => ChatPickerPage(session: _s, title: tr('转发到…')),
            ),
          );
          if (target == null) return;
          if (asCopy) {
            await _sendCopies(target, ids);
          } else {
            await _c.forwardTo(target, ids);
            if (mounted) showSnack(context, tr('已转发到「{chatTitle}」', {'chatTitle': chatTitle(_s, _s.chats[target]!)}));
          }
        case 'stats':
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => MessageStatisticsPage(session: _s, chatId: widget.chatId, messageId: id),
            ),
          );
        case 'save':
          await saveToGallery(context, mediaPath!, video: content.type != 'messagePhoto');
        case 'save_gif':
          await saveGif(_s, gif!);
          if (mounted) showSnack(context, tr('已保存到 GIF'));
        case 'edit':
          setState(() {
            _editing = m;
            _replyTo = null;
          });
          _input.text = text;
          _focus.requestFocus();
        case 'pin':
          if (m.b('is_pinned')) {
            await _s.send('unpinChatMessage', {'chat_id': widget.chatId, 'message_id': id});
          } else {
            await _s.send('pinChatMessage', {'chat_id': widget.chatId, 'message_id': id, 'disable_notification': true, 'only_for_self': false});
          }
        case 'link':
          final r = await _s.send('getMessageLink', {
            'chat_id': widget.chatId,
            'message_id': id,
            'media_timestamp': 0,
            'for_album': false,
            'in_message_thread': false,
          });
          await Clipboard.setData(ClipboardData(text: r.s('link')));
          if (mounted) showSnack(context, tr('链接已复制'));
        case 'select':
          setState(() => _selected.addAll(ids));
        case 'report':
          await reportToTelegram(context, _s, widget.chatId, messageIds: ids);
        case 'delete':
          await _delete(ids, props);
      }
    } catch (e) {
      if (mounted) showSnack(context, e is TdError ? describeError(e) : '$e');
    }
  }

  /// The emoji reactions [m] can have (the most used first), and whether it takes
  /// Stars. Custom emoji (Premium) are left out.
  Future<(List<String>, bool)> _reactionsFor(Json m) async {
    try {
      final r = await _s.send('getMessageAvailableReactions', {'chat_id': widget.chatId, 'message_id': m.i('id'), 'row_size': 8});
      final premium = _s.users.myUser?.b('is_premium') ?? false;
      Iterable<String> emojis(String key) => [
        for (final a in r.l(key))
          if (a.o('type')?.type == 'reactionTypeEmoji' && (premium || !a.b('needs_premium'))) a.o('type')!.s('emoji'),
      ];
      final paid = r.l('top_reactions').any((a) => a.o('type')?.type == 'reactionTypePaid') && !_isSecret && App.settings.shows(Tidied.gifts);
      return ({...emojis('top_reactions'), ...emojis('recent_reactions'), ...emojis('popular_reactions')}.toList(), paid);
    } catch (_) {
      return (const ['👍', '❤️', '🔥', '🎉', '😁', '😢', '🤔', '👏'], false);
    }
  }

  Future<void> _delete(List<int> ids, Json props) async {
    final canRevoke = props.b('can_be_deleted_for_all_users');
    final chat = _c.chat;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(ids.length > 1 ? tr('删除这 {n} 条消息？', {'n': ids.length}) : tr('删除这条消息？')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
          if (props.b('can_be_deleted_only_for_self') || !canRevoke)
            TextButton(onPressed: () => Navigator.pop(context, 'self'), child: Text(canRevoke ? tr('仅为我删除') : tr('删除'))),
          if (canRevoke)
            TextButton(
              onPressed: () => Navigator.pop(context, 'all'),
              style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
              child: Text(chat != null && isPrivateChat(chat) ? tr('同时为对方删除') : tr('为所有人删除')),
            ),
        ],
      ),
    );
    if (choice == null) return;
    await _c.delete(ids, revoke: choice == 'all');
  }

  // ---------- Build ----------

  @override
  Widget build(BuildContext context) => ChatThemeScope(session: _s, chatId: widget.chatId, child: _page(context));

  Widget _page(BuildContext context) {
    return Scaffold(
      // The messages scroll on under the glass header and the pinned message.
      extendBodyBehindAppBar: true,
      appBar: GlassAppBar(floating: true, appBar: _buildAppBar(context)),
      // The input bar floats too: the messages run on under it, and the body's
      // bottom padding says how tall it is.
      extendBody: true,
      // The input bar makes room for the keyboard itself, reaching down behind it:
      // the keyboard's rounded corners (iOS 26) then show the bar, not a gap.
      resizeToAvoidBottomInset: false,
      // As the bottom bar, it is what snack bars sit above: with the keyboard up
      // they show over the input bar instead of hiding behind the keyboard. It
      // follows the text typed itself, so a key typed redraws only the bar.
      bottomNavigationBar: ListenableBuilder(
        listenable: Listenable.merge([_s.chats.chatListenable(widget.chatId), _c, _s.users.secretPulse, _input, _draft, _inline]),
        // The lists in the bar (names to mention, commands, a bot's results) go
        // with what is being typed: leafing through them leaves the keyboard up.
        builder: (context, _) => KeepsKeyboard(child: _buildBottom(context)),
      ),
      body: Stack(
        children: [
          const Positioned.fill(child: ChatWallpaper()),
          Positioned.fill(
            child: Listener(
              onPointerDown: (_) => _closePanel(),
              // Leafing through the messages puts the keyboard away, as on any page.
              child: ListenableBuilder(listenable: Listenable.merge([_c, App.settings]), builder: (context, _) => _buildList(context)),
            ),
          ),
          Builder(
            builder: (context) => Positioned(
              top: MediaQuery.paddingOf(context).top + _pinnedGap,
              // As far from the screen's sides as the header's glass above it.
              left: _floatSide,
              right: _floatSide,
              child: Column(
                children: [
                  // A voice chat going on here.
                  if (_isGroupLike)
                    ListenableBuilder(
                      listenable: _s.chats.chatListenable(widget.chatId),
                      builder: (context, _) => _hasVideoChat && !_selecting
                          ? Padding(
                              padding: const EdgeInsets.only(bottom: 6),
                              child: VideoChatBanner(session: _s, chatId: widget.chatId),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ListenableBuilder(
                    listenable: _c,
                    builder: (context, _) => Reveal(child: _pinnedBar(context)),
                  ),
                ],
              ),
            ),
          ),
          Builder(
            builder: (context) => Positioned(
              right: 12,
              // Above the floating input bar.
              bottom: MediaQuery.paddingOf(context).bottom + 8,
              child: IgnorePointer(
                ignoring: !_showJump,
                child: AnimatedScale(
                  scale: _showJump ? 1 : 0.4,
                  duration: Motion.short,
                  curve: _showJump ? Curves.easeOutBack : Curves.easeIn,
                  child: AnimatedOpacity(
                    opacity: _showJump ? 1 : 0,
                    duration: Motion.short,
                    child: ListenableBuilder(
                      listenable: _s.chats.chatListenable(widget.chatId),
                      builder: (context, _) => JumpButton(unread: _s.chats[widget.chatId]?.i('unread_count') ?? 0, onPressed: _jumpToBottom),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// In comments, whether the discussion group lets people who have not joined it comment.
  bool get _commentsWithoutJoining {
    final type = _c.chat?.o('type');
    if (!_comments || type?.type != 'chatTypeSupergroup') return false;
    return !(_s.users.supergroups[type!.i('supergroup_id')]?.b('join_to_send_messages') ?? true);
  }

  /// Whether this account can post here (false for channels it only reads, etc.).
  bool get _canWrite {
    final chat = _c.chat;
    if (chat == null || _savedFromElsewhere) return false;
    final secret = secretChatState(_s, chat);
    if (secret == 'secretChatStatePending' || secret == 'secretChatStateClosed') return false;
    final type = chat.o('type');
    if (type?.type == 'chatTypeSupergroup') {
      final status = _s.users.supergroups[type!.i('supergroup_id')]?.o('status')?.type;
      if (status == 'chatMemberStatusBanned') return false;
      if (status == 'chatMemberStatusLeft' && !_commentsWithoutJoining) return false;
      final admin = status == 'chatMemberStatusCreator' || status == 'chatMemberStatusAdministrator';
      if (isChannelChat(chat)) return admin;
      final topic = _topic;
      if (topic != null && !canWriteInTopic(_s, chat, _s.topics.info(widget.chatId, topic.isGeneral ? 0 : topic.id) ?? topic.topicInfo)) return false;
      return admin || (chat.o('permissions')?.b('can_send_basic_messages') ?? true);
    }
    if (type?.type == 'chatTypeBasicGroup') {
      return _s.users.basicGroups[type!.i('basic_group_id')]?.o('status')?.type != 'chatMemberStatusLeft';
    }
    return true;
  }

  List<Json> get _selectedMessages => [
    for (final m in _c.messages.reversed)
      if (_selected.contains(m.i('id'))) m,
  ];

  Future<void> _copySelected() async {
    final text = _selectedMessages
        .where((m) => messageRestriction(_s, m) == null)
        .map((m) => contentText(m.o('content')))
        .where((t) => t.isNotEmpty)
        .join('\n\n');
    if (text.isEmpty) {
      showSnack(context, tr('选中的消息里没有文字'));
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(_selected.clear);
    showSnack(context, tr('已复制'));
  }

  /// Restricted content goes out as copies: files are downloaded first, which
  /// can take a while for large ones.
  Future<void> _sendCopies(int target, List<int> ids) async {
    final messages = [
      for (final m in _c.messages.reversed)
        if (ids.contains(m.i('id')) && canCopy(m)) m,
    ];
    final where = chatTitle(_s, _s.chats[target]!);
    final skipped = ids.length - messages.length;
    if (messages.isEmpty) {
      showSnack(context, tr('这类消息没法以副本发送'));
      return;
    }
    showSnack(context, tr('正在准备副本…'));
    final failed = await _c.sendCopiesTo(target, messages) + skipped;
    if (!mounted) return;
    showSnack(
      context,
      failed == 0 ? tr('已以副本发到「{where}」', {'where': where}) : tr('已以副本发到「{where}」，有 {failed} 条没能发出（文件没下载下来或这类消息不能复制）', {'where': where, 'failed': failed}),
    );
  }

  Future<void> _forwardSelected() async {
    final ids = [for (final m in _selectedMessages) m.i('id')];
    final target = await Navigator.push<int>(
      context,
      MaterialPageRoute(
        builder: (_) => ChatPickerPage(session: _s, title: tr('转发 {n} 条消息到…', {'n': ids.length})),
      ),
    );
    if (target == null || !mounted) return;
    try {
      if (chatIsProtected(_c.chat)) {
        // Telegram refuses to forward them.
        setState(_selected.clear);
        await _sendCopies(target, ids);
        return;
      }
      await _c.forwardTo(target, ids);
      if (!mounted) return;
      setState(_selected.clear);
      showSnack(context, tr('已转发到「{chatTitle}」', {'chatTitle': chatTitle(_s, _s.chats[target]!)}));
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _deleteSelected() async {
    final ids = _selected.toList();
    final chat = _c.chat;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('删除 {n} 条消息？', {'n': ids.length})),
        content: Text(tr('对方或其他成员那一侧，只有你有权撤回的消息才会被一并删除。')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
          TextButton(onPressed: () => Navigator.pop(context, 'self'), child: Text(tr('仅为我删除'))),
          TextButton(
            onPressed: () => Navigator.pop(context, 'all'),
            style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
            child: Text(chat != null && isPrivateChat(chat) ? tr('同时为对方删除') : tr('为所有人删除')),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    try {
      await _c.delete(ids, revoke: choice == 'all');
      if (mounted) setState(_selected.clear);
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  PreferredSizeWidget _selectionBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AppBar(
      forceMaterialTransparency: true,
      leading: IconButton(icon: const Icon(Icons.close), tooltip: tr('取消选择'), onPressed: () => setState(_selected.clear)),
      centerTitle: false,
      titleSpacing: 0,
      title: Text(tr('已选择 {n} 条', {'n': _selected.length})),
      actions: [
        IconButton(icon: const Icon(Icons.copy), tooltip: tr('复制'), onPressed: _copySelected),
        IconButton(icon: const Icon(Icons.shortcut), tooltip: tr('转发'), onPressed: _forwardSelected),
        IconButton(
          icon: Icon(Icons.delete_outline, color: scheme.error),
          tooltip: tr('删除'),
          onPressed: _deleteSelected,
        ),
      ],
    );
  }

  /// Bar under the title that shows the chat's pinned message and jumps to it.
  /// Between the header and the pinned message floating under it.
  static const _pinnedGap = 6.0;
  static const _pinnedHeight = 54.0;

  /// The chat's pinned message, floating under the header; tapping it jumps there.
  Widget? _pinnedBar(BuildContext context) {
    if (chatRestriction(_s, _c.chat) != null) return null;
    final pinned = _c.pinned;
    if (pinned == null || _selecting) return null;
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: _pinnedHeight,
      child: Glass(
        borderRadius: BorderRadius.circular(Radii.large),
        shadow: true,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () => _jumpTo(pinned.i('id')),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
              child: Row(
                children: [
                  Container(
                    width: 3,
                    height: 34,
                    decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(2)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          tr('置顶消息'),
                          style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600, fontSize: 13),
                        ),
                        Text(
                          messagePreview(_s, pinned),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13.5, color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.push_pin, size: 18, color: scheme.outline),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar(BuildContext context) {
    if (_selecting) return _selectionBar(context);
    final scheme = Theme.of(context).colorScheme;
    final thread = widget.thread;
    if (thread != null && thread.isTopic) return _topicAppBar(context, thread);
    if (thread != null && thread.isSaved) return _savedAppBar(context, thread);
    if (thread != null) {
      // Comments: how many, under the channel's name.
      return AppBar(
        forceMaterialTransparency: true,
        titleSpacing: 0,
        centerTitle: false,
        title: ListenableBuilder(
          listenable: Listenable.merge([_c, _s.chats.chatListenable(thread.channelId)]),
          builder: (context, _) {
            final channel = _s.chats[thread.channelId];
            // No avatar here: the text keeps as far from the capsule's left end
            // as from its right (7 of the capsule's own, and 7).
            return Padding(
              padding: const EdgeInsets.only(left: 7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    thread.replyCount == 0 ? tr('评论') : tr('{n} 条评论', {'n': thread.replyCount}),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600),
                  ),
                  if (channel != null)
                    Text(
                      chatTitle(_s, channel),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w400, color: scheme.onSurfaceVariant),
                    ),
                ],
              ),
            );
          },
        ),
      );
    }
    return AppBar(
      forceMaterialTransparency: true,
      titleSpacing: 0,
      centerTitle: false,
      title: InkWell(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ChatInfoPage(session: _s, chatId: widget.chatId, fromChat: true),
          ),
        ),
        child: ListenableBuilder(
          listenable: Listenable.merge([
            _s.chats.chatListenable(widget.chatId),
            if ((_s.chats[widget.chatId] == null ? 0 : privateUserId(_s.chats[widget.chatId]!)) != 0)
              _s.users.userListenable(privateUserId(_s.chats[widget.chatId]!)),
          ]),
          builder: (context, _) {
            final chat = _s.chats[widget.chatId];
            if (chat == null) return const SizedBox.shrink();
            final (subtitle, active) = _subtitle(chat);
            return Row(
              children: [
                CapsuleAvatar(
                  builder: (size) => ChatAvatarHero(session: _s, chatId: widget.chatId, size: size),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              '${isSecretChat(chat) ? '🔒 ' : ''}${chatTitle(_s, chat)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600),
                            ),
                          ),
                          EmojiStatusBadge(session: _s, status: chatEmojiStatus(_s, chat), size: 18),
                        ],
                      ),
                      if (subtitle.isNotEmpty)
                        // "typing…" and "online" cross-fade rather than flick.
                        FadeSwap(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            subtitle,
                            key: ValueKey(subtitle),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w400, color: active ? scheme.primary : scheme.onSurfaceVariant),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
      // Calls and AI live in the input bar's "more" panel.
      actions: [
        if (_isSecret && secretChatState(_s, _s.chats[widget.chatId]!) == 'secretChatStateReady')
          ListenableBuilder(
            listenable: _s.chats.chatListenable(widget.chatId),
            builder: (context, _) {
              final chat = _s.chats[widget.chatId]!;
              final ttl = chat.i('message_auto_delete_time');
              return TextButton.icon(
                style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6), minimumSize: const Size(0, 40)),
                icon: Icon(ttl == 0 ? Icons.timer_off_outlined : Icons.timer_outlined, size: 22),
                label: Text(ttl == 0 ? '' : ttlText(ttl).replaceAll(' ', '')),
                onPressed: () => pickSelfDestructTime(context, _s, chat),
              );
            },
          ),
        // Messages waiting to go out later, from here or another device.
        ListenableBuilder(
          listenable: _s.chats.chatListenable(widget.chatId),
          builder: (context, _) => _s.chats[widget.chatId]?.b('has_scheduled_messages') ?? false
              ? IconButton(icon: const Icon(Icons.schedule_send_outlined), tooltip: tr('定时消息'), onPressed: _openScheduled)
              : const SizedBox.shrink(),
        ),
        // A group with topics seen as one stream: back to its list of topics.
        ListenableBuilder(
          listenable: Listenable.merge([_s.chats.chatListenable(widget.chatId), _s.users.groupListenable(_supergroupId)]),
          builder: (context, _) => isForumChat(_s, _s.chats[widget.chatId])
              ? IconButton(icon: const Icon(Icons.forum_outlined), tooltip: tr('以话题形式查看'), onPressed: _viewAsTopics)
              : const SizedBox.shrink(),
        ),
        // Saved Messages seen as one chat: back to it by source.
        if (widget.thread == null && _s.chats[widget.chatId] != null && isSavedMessages(_s, _s.chats[widget.chatId]!))
          IconButton(
            icon: const Icon(Icons.folder_copy_outlined),
            tooltip: tr('按来源分组查看'),
            onPressed: () {
              Extras.instance.savedAsOneChat = false;
              Navigator.pushReplacement(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => SavedMessagesPage(session: _s, chatId: widget.chatId),
                ),
              );
            },
          ),
        IconButton(icon: const Icon(Icons.search), tooltip: tr('搜索'), onPressed: _openSearch),
      ],
    );
  }

  bool get _isGroupLike {
    final type = _s.chats[widget.chatId]?.o('type')?.type;
    return widget.thread == null && (type == 'chatTypeSupergroup' || type == 'chatTypeBasicGroup');
  }

  /// A voice chat goes on (or is planned) in this chat, and voice chats are
  /// not put out of sight (CCGram 净化).
  bool get _hasVideoChat => _isGroupLike && App.settings.shows(Tidied.voiceChats) && (_s.chats[widget.chatId]?.o('video_chat')?.i('group_call_id') ?? 0) != 0;

  int get _supergroupId {
    final type = _s.chats[widget.chatId]?.o('type');
    return type?.type == 'chatTypeSupergroup' ? type!.i('supergroup_id') : 0;
  }

  Future<void> _viewAsTopics() async {
    try {
      await _s.send('toggleChatViewAsTopics', {'chat_id': widget.chatId, 'view_as_topics': true});
    } catch (_) {
      // Only how this account sees it; the list opens all the same.
    }
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ForumTopicsPage(session: _s, chatId: widget.chatId),
      ),
    );
  }

  /// A topic on its own: its icon and name, under the group's.
  /// A part of Saved Messages: where its messages came from.
  PreferredSizeWidget _savedAppBar(BuildContext context, MessageThread saved) {
    final topic = saved.savedTopic!;
    return AppBar(
      forceMaterialTransparency: true,
      titleSpacing: 0,
      centerTitle: false,
      title: Row(
        children: [
          CapsuleAvatar(
            builder: (size) => SavedTopicAvatar(session: _s, topic: topic, size: size),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  savedTopicTitle(_s, topic),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600),
                ),
                Text(tr('收藏夹'), style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
      actions: [IconButton(icon: const Icon(Icons.search), tooltip: tr('搜索'), onPressed: _openSearch)],
    );
  }

  PreferredSizeWidget _topicAppBar(BuildContext context, MessageThread topic) {
    final scheme = Theme.of(context).colorScheme;
    return AppBar(
      forceMaterialTransparency: true,
      titleSpacing: 0,
      centerTitle: false,
      title: InkWell(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => ChatInfoPage(session: _s, chatId: widget.chatId),
          ),
        ),
        child: ListenableBuilder(
          listenable: Listenable.merge([_s.chats.chatListenable(widget.chatId), _s.topics.listenable(widget.chatId)]),
          builder: (context, _) {
            final chat = _s.chats[widget.chatId];
            final info = _s.topics.info(widget.chatId, topic.isGeneral ? 0 : topic.id) ?? topic.topicInfo;
            final typing = _s.chats.typingIn(widget.chatId);
            final subtitle = typing.isNotEmpty ? _subtitle(chat!).$1 : (chat == null ? '' : chatTitle(_s, chat));
            return Row(
              children: [
                // In the room an avatar takes there, so it sits as far from the
                // capsule's end as from its top and bottom.
                SizedBox.square(
                  dimension: 38,
                  child: Center(
                    child: TopicIcon(session: _s, info: info, size: 32),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              info?.s('name') ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600),
                            ),
                          ),
                          if (info?.b('is_closed') ?? false)
                            Padding(
                              padding: const EdgeInsets.only(left: 4),
                              child: Icon(Icons.lock_outline, size: 15, color: scheme.outline),
                            ),
                        ],
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w400, color: typing.isNotEmpty ? scheme.primary : scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
      actions: [IconButton(icon: const Icon(Icons.search), tooltip: tr('搜索'), onPressed: _openSearch)],
    );
  }

  (String, bool) _subtitle(Json chat) {
    final typing = _s.chats.typingIn(widget.chatId);
    if (typing.isNotEmpty) {
      final who = isPrivateChat(chat) ? '' : '${userDisplayName(_s.users.users[typing.first.senderId])} ';
      return ('$who${chatActionText(typing.first.action)}', true);
    }
    if (isSavedMessages(_s, chat)) return ('', false);
    final type = chat.o('type');
    switch (type?.type) {
      case 'chatTypePrivate':
      case 'chatTypeSecret':
        final user = _s.users.users[privateUserId(chat)];
        return (userStatusText(user), isUserOnline(user));
      case 'chatTypeBasicGroup':
        final g = _s.users.basicGroups[type!.i('basic_group_id')];
        return (memberCountText(g?.i('member_count') ?? 0, channel: false), false);
      case 'chatTypeSupergroup':
        final id = type!.i('supergroup_id');
        var count = _s.users.supergroups[id]?.i('member_count') ?? 0;
        if (count == 0) count = _s.users.supergroupFull[id]?.i('member_count') ?? 0;
        if (count == 0) return (isChannelChat(chat) ? tr('频道') : tr('群组'), false);
        return (memberCountText(count, channel: isChannelChat(chat)), false);
    }
    return ('', false);
  }

  Widget _buildList(BuildContext context) {
    // Not to be shown in iOS apps: Telegram's reason instead of the messages.
    final restriction = chatRestriction(_s, _c.chat);
    if (restriction != null) return CenteredMessage(icon: Icons.block, title: tr('无法显示这个对话'), subtitle: restriction);
    final messages = _c.messages;
    if (!_c.initialLoaded && messages.isEmpty) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.5));
    }
    if (messages.isEmpty) {
      return Center(child: CenterPill(text: tr('还没有消息')));
    }
    final chat = _c.chat;
    final isGroup = chat != null && isGroupChat(chat);
    final target = _c.initialTargetId == 0 ? -1 : _c.indexOf(_c.initialTargetId);
    // Everything a message's item is drawn from, besides the message itself.
    final inputs = (_itemsVersion, isGroup, _selecting, Object.hashAllUnordered(_selected), _canWrite, Theme.of(context).colorScheme);
    if (inputs != _itemsFor) {
      _items.clear();
      _itemsFor = inputs;
    }
    // The oldest message can come out from under the header and the pinned message.
    // The newest message can come out from under the floating input bar.
    final bottom = MediaQuery.paddingOf(context).bottom + _bottomGap;
    if (bottom != _listBottom && _itemScroll.isAttached) _inset.moved(bottom - _listBottom);
    _listBottom = bottom;
    final top = _listTop =
        MediaQuery.paddingOf(context).top +
        (_c.pinned != null && !_selecting ? _pinnedGap + _pinnedHeight : 0) +
        (_hasVideoChat && !_selecting ? _pinnedGap + 58 : 0) +
        8;
    // The messages fade in once loaded rather than popping up.
    return HeroMode(
      enabled: !_scrollingFar,
      child: Appear(since: DateTime.now(), duration: Motion.short, child: _messageList(isGroup, target, top)),
    );
  }

  Widget _messageList(bool isGroup, int target, double top) {
    final messages = _c.messages;
    return ScrollablePositionedList.builder(
      key: _listBox,
      reverse: true,
      // Only read when the list is first built: start at the first unread message
      // (or the message being jumped to) instead of the bottom.
      initialScrollIndex: target > 0 ? target : 0,
      initialAlignment: target > 0 ? 0.55 : 0,
      itemScrollController: _itemScroll,
      itemPositionsListener: _positions,
      physics: FollowBottomInset(_inset),
      padding: EdgeInsets.only(top: top, bottom: _listBottom),
      itemCount: messages.length + 1,
      itemBuilder: (context, index) {
        if (index >= messages.length) {
          return SizedBox(
            height: 44,
            child: _c.loadingOlder ? const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))) : null,
          );
        }
        return _buildItem(context, index, isGroup);
      },
    );
  }

  bool _sameSender(Json a, Json b) => senderIdOf(a.o('sender_id')) == senderIdOf(b.o('sender_id')) && a.o('sender_id')?.type == b.o('sender_id')?.type;

  /// Album id of a photo / video message, 0 for everything else. Only photos and
  /// videos are merged into one bubble; file and music albums stay separate.
  static int _albumOf(Json m) {
    final type = m.o('content')?.type;
    return type == 'messagePhoto' || type == 'messageVideo' ? m.i('media_album_id') : 0;
  }

  Widget _buildItem(BuildContext context, int index, bool isGroup) => _items[_c.messages[index].i('id')] ??= _newItem(context, index, isGroup);

  Widget _newItem(BuildContext context, int index, bool isGroup) {
    final m = _c.messages[index];
    final item = _buildMessage(context, index, isGroup);
    // An album member drawn by the album's newest message: nothing to show.
    if (item is SizedBox) return item;
    // A message that just came in opens up at the bottom and rises into place,
    // nudging the ones above it up.
    final outgoing = m.b('is_outgoing');
    return Appear(
      key: ValueKey(('message', m.i('id'))),
      since: _c.arrivedAt(m.i('id')),
      grow: true,
      scale: 0.9,
      alignment: outgoing ? Alignment.bottomRight : Alignment.bottomLeft,
      child: item,
    );
  }

  Widget _buildMessage(BuildContext context, int index, bool isGroup) {
    final messages = _c.messages;
    final m = messages[index];
    _c.markViewed(m);

    // An album is drawn once, by its newest message; the other members take no space.
    final album = _albumOf(m);
    if (album != 0 && index > 0 && _albumOf(messages[index - 1]) == album) return const SizedBox.shrink();
    var end = index;
    while (album != 0 && end + 1 < messages.length && _albumOf(messages[end + 1]) == album) {
      end++;
    }
    final group = end > index ? messages.sublist(index, end + 1).reversed.toList() : null; // oldest first
    final first = messages[end];
    // What the bubble is "about": the member carrying the caption, else the oldest one.
    final shown = group == null ? m : group.firstWhere((g) => contentText(g.o('content')).isNotEmpty, orElse: () => first);
    final ids = group == null ? [m.i('id')] : [for (final g in group) g.i('id')];

    final older = end + 1 < messages.length ? messages[end + 1] : null;
    final newer = index > 0 ? messages[index - 1] : null;

    final newDay = older == null ? _c.reachedTop : !sameDay(older.i('date'), first.i('date'));
    final anchor = _c.unreadAnchorId;
    final firstUnread = _c.unreadCountAtOpen > 0 && !first.b('is_outgoing') && first.i('id') > anchor && (older != null && older.i('id') <= anchor);
    final olderBreaks =
        older == null || newDay || firstUnread || serviceText(_s, older) != null || !_sameSender(older, first) || first.i('date') - older.i('date') > 600;
    final newerBreaks =
        newer == null ||
        serviceText(_s, newer) != null ||
        !_sameSender(newer, m) ||
        !sameDay(newer.i('date'), m.i('date')) ||
        newer.i('date') - m.i('date') > 600;

    final isService = serviceText(_s, shown) != null;
    final sent = shown.o('sending_state') == null;
    Widget bubble = MessageBubble(
      key: ValueKey(m.i('id')),
      session: _s,
      controller: _c,
      message: shown,
      album: group,
      isGroup: isGroup,
      showSender: olderBreaks,
      showAvatar: newerBreaks,
      flash: ids.contains(_c.flashId),
      onReplyTap: _jumpTo,
      onLongPress: (lift) => _showMenu(shown, ids, lift),
      onTextTap: _onTextTap,
      onSenderTap: _onSenderTap,
      onComments: widget.thread == null && shown.b('is_channel_post') ? _openComments : null,
    );

    if (_selecting) {
      final selected = _selected.containsAll(ids);
      final scheme = Theme.of(context).colorScheme;
      bubble = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: isService ? null : () => setState(() => selected ? _selected.removeAll(ids) : _selected.addAll(ids)),
        child: ColoredBox(
          color: selected ? scheme.primary.withValues(alpha: 0.14) : Colors.transparent,
          child: Row(
            children: [
              if (!isService)
                Padding(
                  padding: const EdgeInsets.only(left: 10),
                  child: Icon(selected ? Icons.check_circle : Icons.radio_button_unchecked, size: 22, color: selected ? scheme.primary : scheme.outline),
                ),
              // The bubble itself must not react to taps while selecting.
              Expanded(child: AbsorbPointer(child: bubble)),
            ],
          ),
        ),
      );
    } else if (!isService && sent && _canWrite) {
      bubble = SwipeToReply(
        onReply: () {
          setState(() {
            _replyTo = shown;
            _editing = null;
          });
          _focus.requestFocus();
        },
        child: bubble,
      );
    }

    // A deleted message breaks up into dust before it goes (as in Telegram).
    bubble = DustOut(leaving: ids.every(_c.isLeaving), duration: ChatController.leaveTime, fromRight: shown.b('is_outgoing'), child: bubble);

    // In comments, the post they answer comes first, and the comments under it.
    final opensThread = widget.thread != null && ids.any(widget.thread!.isStarter);
    if (!newDay && !firstUnread && !opensThread) return bubble;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (newDay) CenterPill(text: formatDayHeader(first.i('date'))),
        if (firstUnread)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.symmetric(vertical: 3),
            color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.75),
            child: Text(
              tr('以下是未读消息'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: Theme.of(context).colorScheme.primary),
            ),
          ),
        bubble,
        if (opensThread)
          ListenableBuilder(
            listenable: _c,
            builder: (context, _) => CenterPill(text: widget.thread!.replyCount == 0 ? tr('还没有评论，来说两句') : tr('评论区')),
          ),
      ],
    );
  }

  /// Opens the comments under a channel post.
  Future<void> _openComments(Json post) async {
    try {
      final info = await _s.send('getMessageThread', {'chat_id': widget.chatId, 'message_id': post.i('id')});
      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatPage(
            session: _s,
            chatId: info.i('chat_id'),
            thread: MessageThread.fromInfo(info, channelId: widget.chatId),
          ),
        ),
      );
    } catch (e) {
      if (mounted) showSnack(context, tr('打不开评论：{e}', {'e': describeError(e)}));
    }
  }

  // ---------- Bottom bar ----------

  Widget _buildBottom(BuildContext context) {
    final chat = _c.chat;
    if (chat == null || chatRestriction(_s, chat) != null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final type = chat.o('type');
    Widget bar(String label, VoidCallback? onTap) => Material(
      type: MaterialType.transparency,
      child: _KeyboardRoom(
        keyboard: _keyboardHeight,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(_floatSide, 0, _floatSide, _floatGap),
          child: SizedBox(
            height: 50,
            width: double.infinity,
            child: Glass(
              borderRadius: BorderRadius.circular(25),
              shadow: true,
              child: TextButton(
                style: TextButton.styleFrom(shape: const StadiumBorder()),
                onPressed: onTap,
                child: Text(label, style: const TextStyle(fontSize: 16)),
              ),
            ),
          ),
        ),
      ),
    );

    Future<void> run(String method, Json params) async {
      try {
        await _s.send(method, params);
      } catch (e) {
        if (context.mounted) showSnack(context, describeError(e));
      }
    }

    if (_savedFromElsewhere) return bar(tr('这里是从「{name}」收藏的消息', {'name': savedTopicTitle(_s, widget.thread!.savedTopic!)}), null);
    final secret = secretChatState(_s, chat);
    if (secret == 'secretChatStatePending') return bar(tr('等待对方上线以建立私密聊天…'), null);
    if (secret == 'secretChatStateClosed') return bar(tr('私密聊天已结束'), null);

    if (type?.type == 'chatTypeSupergroup') {
      final sg = _s.users.supergroups[type!.i('supergroup_id')];
      final status = sg?.o('status')?.type;
      if (status == 'chatMemberStatusLeft' && !_commentsWithoutJoining) {
        return bar(_comments ? tr('加入讨论组后才能评论') : (isChannelChat(chat) ? tr('加入频道') : tr('加入群组')), () => run('joinChat', {'chat_id': widget.chatId}));
      }
      if (status == 'chatMemberStatusBanned') return bar(tr('你已被移出'), null);
      final admin = status == 'chatMemberStatusCreator' || status == 'chatMemberStatusAdministrator';
      if (isChannelChat(chat) && !admin) {
        final muted = isChatMuted(_s, chat);
        return bar(muted ? tr('取消静音') : tr('静音'), () => setChatMuted(_s, chat, !muted).catchError((Object e) => const <String, dynamic>{}));
      }
      if (!admin && !(chat.o('permissions')?.b('can_send_basic_messages') ?? true)) return bar(tr('该群组已禁止发言'), null);
      final topic = _topic;
      if (topic != null && !canWriteInTopic(_s, chat, _s.topics.info(widget.chatId, topic.isGeneral ? 0 : topic.id) ?? topic.topicInfo)) {
        return bar(tr('话题已关闭'), null);
      }
    } else if (type?.type == 'chatTypeBasicGroup') {
      final g = _s.users.basicGroups[type!.i('basic_group_id')];
      if (g?.o('status')?.type == 'chatMemberStatusLeft') return bar(tr('你已不在这个群组'), null);
    } else if (isBotChat(_s, chat) && _c.initialLoaded && _c.messages.isEmpty) {
      return bar(tr('开始'), () => _c.sendText('/start').catchError((Object e) {}));
    }

    final hasText = _input.text.trim().isNotEmpty;
    // 图文混排: photos are waiting to go out with the text.
    final mixed = _draft.isNotEmpty && _editing == null;
    final lineHeight = _oneLineFieldHeight(context);
    final banner = _editing ?? _replyTo;
    return Material(
      type: MaterialType.transparency,
      child: _KeyboardRoom(
        keyboard: _keyboardHeight,
        panel: switch (_panel) {
          _Panel.stickers => StickerPanel(
            key: const ValueKey(_Panel.stickers),
            session: _s,
            chatId: widget.chatId,
            onPick: _sendSticker,
            onGif: _sendGif,
            // Secret chats take no custom emoji.
            onCustomEmoji: _isSecret ? null : _insertCustomEmoji,
          ),
          _Panel.voice => VoicePanel(key: const ValueKey(_Panel.voice), onSend: _sendVoice, onError: (message) => showSnack(context, message)),
          _Panel.photos => PhotoPanel(key: const ValueKey(_Panel.photos), draft: _draft, onSend: _sendDraft, onBrowse: _browsePhotos),
          _Panel.more => KeyedSubtree(key: const ValueKey(_Panel.more), child: _morePanel(context)),
          _Panel.botKeyboard => switch (replyKeyboardOf(_markupMessage)) {
            final markup? => ReplyKeyboardPanel(key: const ValueKey(_Panel.botKeyboard), markup: markup, onPress: _pressKeyboardButton),
            null => null,
          },
          null => null,
        },
        panelHeight: switch (replyKeyboardOf(_markupMessage)) {
          final markup? when _panel == _Panel.botKeyboard && markup.b('resize_keyboard') => math.min(replyKeyboardHeight(markup), _panelHeight(context)),
          _ => _panelHeight(context),
        },
        keyboardComing: _focus.hasFocus,
        // A card floating over the messages, its corners following the field's.
        child: Padding(
          padding: const EdgeInsets.fromLTRB(_floatSide, 0, _floatSide, _floatGap),
          child: Glass(
            borderRadius: BorderRadius.circular(lineHeight / 2 + _inputMargin),
            shadow: true,
            // Its own Material, so the lists in it (mentions, commands) show their ink over the glass.
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Reveal(
                    child: !_inline.active ? null : InlineResultsPanel(query: _inline, onPick: _sendInline, onButton: _openInlineButton),
                  ),
                  Reveal(
                    child: _quickReplyResults.isEmpty
                        ? null
                        : ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 220),
                            child: ListView(
                              shrinkWrap: true,
                              padding: EdgeInsets.zero,
                              children: [
                                for (final q in _quickReplyResults)
                                  ListTile(
                                    dense: true,
                                    leading: const Icon(Icons.bolt_outlined),
                                    title: Text('/${q.s('name')}', style: const TextStyle(fontWeight: FontWeight.w600)),
                                    subtitle: Text(contentText(q.o('first_message')?.o('content')), maxLines: 1, overflow: TextOverflow.ellipsis),
                                    trailing: q.i('message_count') > 1 ? Text(tr('{n} 条', {'n': q.i('message_count')})) : null,
                                    onTap: () => _sendQuickReply(q),
                                  ),
                              ],
                            ),
                          ),
                  ),
                  Reveal(
                    child: _commandResults.isEmpty
                        ? null
                        : ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 220),
                            child: BotCommandList(
                              session: _s,
                              commands: _commandResults,
                              showBots: _commandResults.map((c) => c.botId).toSet().length > 1,
                              onPick: _sendCommand,
                            ),
                          ),
                  ),
                  Reveal(
                    child: _mentionResults.isEmpty
                        ? null
                        : ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 190),
                            child: ListView(
                              shrinkWrap: true,
                              padding: EdgeInsets.zero,
                              children: [
                                for (final m in _mentionResults)
                                  ListTile(
                                    dense: true,
                                    leading: UserAvatar(session: _s, userId: m.o('member_id')!.i('user_id'), size: 32),
                                    title: Text(userDisplayName(_s.users.users[m.o('member_id')!.i('user_id')]), maxLines: 1, overflow: TextOverflow.ellipsis),
                                    trailing: usernameOf(_s.users.users[m.o('member_id')!.i('user_id')]) == null
                                        ? null
                                        : Text(
                                            '@${usernameOf(_s.users.users[m.o('member_id')!.i('user_id')])}',
                                            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                                          ),
                                    onTap: () => _insertMention(m.o('member_id')!.i('user_id')),
                                  ),
                              ],
                            ),
                          ),
                  ),
                  Reveal(
                    child: _suggestions.isEmpty || !_aiHere
                        ? null
                        : SizedBox(
                            height: 46,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.fromLTRB(10, 8, 10, 2),
                              children: [
                                for (final r in _suggestions)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: ActionChip(
                                      avatar: const Icon(Icons.auto_awesome, size: 16),
                                      label: Text(r),
                                      onPressed: () {
                                        _input.text = r;
                                        _input.selection = TextSelection.collapsed(offset: r.length);
                                        setState(() => _suggestions = []);
                                        _focus.requestFocus();
                                      },
                                    ),
                                  ),
                                IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => setState(() => _suggestions = [])),
                              ],
                            ),
                          ),
                  ),
                  Reveal(
                    child: banner == null
                        ? null
                        : Padding(
                            padding: const EdgeInsets.fromLTRB(12, 6, 4, 0),
                            child: Row(
                              children: [
                                Icon(_editing != null ? Icons.edit : Icons.reply, color: scheme.primary, size: 22),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        _editing != null ? tr('编辑消息') : tr('回复 {senderName}', {'senderName': senderName(_s, banner.o('sender_id'))}),
                                        style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600, fontSize: 13),
                                      ),
                                      Text(
                                        _editing == null && _c.quote?.messageId == banner.i('id') ? '「${_c.quote!.text}」' : messagePreview(_s, banner),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 13.5, color: scheme.onSurfaceVariant),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.close, size: 20),
                                  onPressed: () {
                                    if (_editing != null) _input.clear();
                                    _c.quote = null;
                                    setState(() {
                                      _editing = null;
                                      _replyTo = null;
                                    });
                                  },
                                ),
                              ],
                            ),
                          ),
                  ),
                  // QQ-style: the whole width for typing, the send button beside it once
                  // there is something to send, and the other ways to send below. The
                  // button is as tall as one line of the field, so the bar keeps its
                  // height when it comes; the field sits the same distance from the top
                  // as from the sides. Photos picked to go with the text show in the
                  // field above it, as they will be sent.
                  Padding(
                    padding: const EdgeInsets.fromLTRB(_inputMargin, _inputMargin, _inputMargin, 2),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        // A bot's menu button: its Mini App.
                        if (_editing == null && !hasText && !mixed && _menuButton != null)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: SizedBox(
                              height: lineHeight,
                              child: FilledButton.tonalIcon(
                                style: FilledButton.styleFrom(
                                  minimumSize: Size(0, lineHeight),
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  // Round at its ends, as the field beside it is.
                                  shape: const StadiumBorder(),
                                ),
                                onPressed: _openMenuButton,
                                icon: const Icon(Icons.apps_rounded, size: 18),
                                label: ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 96),
                                  child: Text(_menuButton!.s('text'), maxLines: 1, overflow: TextOverflow.ellipsis),
                                ),
                              ),
                            ),
                          )
                        // The bots' commands, as the official apps' menu button.
                        else if (_editing == null && !hasText && !mixed && _c.chat != null && botCommandsIn(_s, _c.chat!).isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: SizedBox.square(
                              dimension: lineHeight,
                              child: IconButton.filledTonal(
                                padding: EdgeInsets.zero,
                                tooltip: tr('机器人命令'),
                                onPressed: _openCommands,
                                icon: const Text('/', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                              ),
                            ),
                          ),
                        Expanded(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Theme.of(context).inputDecorationTheme.fillColor,
                              borderRadius: BorderRadius.circular(lineHeight / 2),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Reveal(child: mixed && _panel != _Panel.photos ? _draftStrip() : null),
                                Listener(
                                  onPointerDown: (_) => _tapFromFocused = _focus.hasFocus,
                                  child: TextField(
                                    controller: _input,
                                    focusNode: _focus,
                                    minLines: 1,
                                    maxLines: 6,
                                    textCapitalization: TextCapitalization.sentences,
                                    style: _inputStyle,
                                    onTap: _onInputTap,
                                    decoration: InputDecoration(
                                      hintText: mixed ? tr('写点文字，和图片一起发送') : (_comments ? tr('发表评论') : (_markupHint ?? tr('消息'))),
                                      filled: false,
                                      isDense: true,
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: _inputPadding),
                                      border: InputBorder.none,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        AnimatedSize(
                          duration: Motion.short,
                          curve: Motion.curve,
                          child: FadeSwap(
                            scale: true,
                            alignment: Alignment.bottomRight,
                            child: hasText || mixed
                                ? Padding(key: const ValueKey('send'), padding: const EdgeInsets.only(left: 6), child: _sendButton(lineHeight))
                                : replyKeyboardOf(_markupMessage) != null && _editing == null
                                ? Padding(
                                    key: const ValueKey('keyboard'),
                                    padding: const EdgeInsets.only(left: 6),
                                    child: SizedBox.square(
                                      dimension: lineHeight,
                                      child: IconButton(
                                        padding: EdgeInsets.zero,
                                        tooltip: _panel == _Panel.botKeyboard ? tr('键盘') : tr('机器人键盘'),
                                        color: scheme.onSurfaceVariant,
                                        icon: Icon(_panel == _Panel.botKeyboard ? Icons.keyboard_alt_outlined : Icons.grid_view_rounded, size: 24),
                                        onPressed: () => _panel == _Panel.botKeyboard ? _focus.requestFocus() : _openPanel(_Panel.botKeyboard),
                                      ),
                                    ),
                                  )
                                : SizedBox(key: const ValueKey('none'), height: lineHeight),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Reveal(
                    child: _suggesting ? const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: LinearProgressIndicator(minHeight: 2)) : null,
                  ),
                  _toolRow(scheme),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The photos going with the text, small, each with a cross to leave it out.
  /// Tapping one opens the photos to change the choice.
  Widget _draftStrip() {
    final items = _draft.items;
    return SizedBox(
      height: 74,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, i) =>
            _DraftThumb(key: ValueKey(items[i].id), media: items[i], onTap: () => _openPanel(_Panel.photos), onRemove: () => _draft.remove(items[i])),
      ),
    );
  }

  /// Opening the keyboard from further up the chat brings the newest messages into
  /// view; taps while it is already up only move the cursor.
  void _onInputTap() {
    // Decided by focus, not by the keyboard's height, which stays 0 with a
    // hardware or floating keyboard.
    if (!_tapFromFocused) _jumpToBottom();
  }

  static const _inputStyle = TextStyle(fontSize: 16.5);
  static const _inputPadding = 10.0;
  static const _inputMargin = 10.0;

  /// The floating input bar's distance from the screen's sides (the same as the
  /// header's glass keeps, see [GlassAppBar]), and from what is under it (the
  /// keyboard, a panel, the home indicator's strip).
  static const _floatSide = 10.0;
  static const _floatGap = 6.0;

  /// How tall the text field is with one line in it, at the user's font size.
  static double _oneLineFieldHeight(BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(text: ' ', style: Theme.of(context).textTheme.bodyLarge!.merge(_inputStyle)),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    );
    final line = painter.preferredLineHeight;
    painter.dispose();
    return line + 2 * _inputPadding;
  }

  /// A circle [size] across: the height of one line of the field, so the two line up.
  Widget _sendButton(double size) {
    return GestureDetector(
      // Long press: send without a notification sound, or later.
      onLongPress: _editing != null
          ? null
          : () async {
              HapticFeedback.mediumImpact();
              final later = !_isSecret;
              final online = _canWaitForOnline;
              final effects = _canSendEffects;
              final choice = await showModalBottomSheet<String>(
                context: context,
                showDragHandle: true,
                isScrollControlled: true,
                builder: (context) => SafeArea(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (effects) EffectPicker(session: _s, onPick: (id) => Navigator.pop(context, 'effect:$id')),
                      ListTile(leading: const Icon(Icons.notifications_off_outlined), title: Text(tr('静默发送')), onTap: () => Navigator.pop(context, 'silent')),
                      if (later)
                        ListTile(leading: const Icon(Icons.schedule_send_outlined), title: Text(tr('定时发送')), onTap: () => Navigator.pop(context, 'later')),
                      if (online)
                        ListTile(leading: const Icon(Icons.how_to_reg_outlined), title: Text(tr('对方上线时发送')), onTap: () => Navigator.pop(context, 'online')),
                    ],
                  ),
                ),
              );
              if (!mounted) return;
              switch (choice) {
                case 'silent':
                  _send(when: const SendWhen(silent: true));
                case 'later':
                  final at = await pickSendTime(context);
                  if (at != null && mounted) _send(when: SendWhen(at: at));
                case 'online':
                  _send(when: const SendWhen(whenOnline: true));
                case final String c when c.startsWith('effect:'):
                  _send(when: SendWhen(effectId: int.parse(c.substring(7))));
              }
            },
      child: IconButton.filled(
        style: IconButton.styleFrom(
          fixedSize: Size.square(size),
          minimumSize: Size.square(size),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: _sending
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : Icon(_editing != null ? Icons.check : Icons.arrow_upward),
        onPressed: _send,
      ),
    );
  }

  /// The row under the text field: voice, album, camera, stickers, and the rest.
  /// Editing a message only changes its text, so they wait until that is done.
  Widget _toolRow(ColorScheme scheme) {
    final enabled = _editing == null;
    Widget tool(IconData icon, String label, VoidCallback onPressed) =>
        IconButton(icon: Icon(icon, size: 26), tooltip: label, color: scheme.onSurfaceVariant, onPressed: enabled ? onPressed : null);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          // With the voice panel showing, the same place brings the keyboard back.
          IconButton(
            icon: const Icon(Icons.mic_none_rounded, size: 26),
            tooltip: tr('语音'),
            color: _panel == _Panel.voice ? scheme.primary : scheme.onSurfaceVariant,
            onPressed: enabled ? () => _panel == _Panel.voice ? _focus.requestFocus() : _openPanel(_Panel.voice) : null,
          ),
          IconButton(
            // How many photos are waiting to go with the text.
            icon: Badge(isLabelVisible: _draft.isNotEmpty, label: Text('${_draft.length}'), child: const Icon(Icons.image_outlined, size: 26)),
            tooltip: tr('相册'),
            color: _panel == _Panel.photos ? scheme.primary : scheme.onSurfaceVariant,
            onPressed: enabled ? () => _panel == _Panel.photos ? _closePanel() : _openPanel(_Panel.photos) : null,
          ),
          tool(Icons.photo_camera_outlined, tr('拍照'), () => _attach('camera')),
          // With the stickers showing, the same place brings the keyboard back.
          IconButton(
            icon: FadeSwap(
              scale: true,
              child: Icon(
                _panel == _Panel.stickers ? Icons.keyboard_alt_outlined : Icons.emoji_emotions_outlined,
                key: ValueKey(_panel == _Panel.stickers),
                size: 26,
              ),
            ),
            tooltip: _panel == _Panel.stickers ? tr('键盘') : tr('表情'),
            color: _panel == _Panel.stickers ? scheme.primary : scheme.onSurfaceVariant,
            onPressed: enabled ? () => _panel == _Panel.stickers ? _focus.requestFocus() : _openPanel(_Panel.stickers) : null,
          ),
          IconButton(
            icon: AnimatedRotation(
              turns: _panel == _Panel.more ? 0.125 : 0,
              duration: Motion.short,
              curve: Motion.curve,
              child: const Icon(Icons.add_circle_outline_rounded, size: 26),
            ),
            tooltip: _panel == _Panel.more ? tr('收起') : tr('更多'),
            color: _panel == _Panel.more ? scheme.primary : scheme.onSurfaceVariant,
            onPressed: enabled ? () => _panel == _Panel.more ? _closePanel() : _openPanel(_Panel.more) : null,
          ),
        ],
      ),
    );
  }

  /// Shows [panel] in the keyboard's place. The keyboard goes away; the panel
  /// takes its room, so the messages stay where they are.
  void _openPanel(_Panel panel) {
    _rememberKeyboard();
    _focus.unfocus();
    setState(() => _panel = panel);
  }

  /// Keeps the keyboard's height for chats opened later, whose panels then fit
  /// it from the start.
  void _rememberKeyboard() {
    if (_keyboardFull > 0 && _keyboardFull != App.settings.keyboardHeight) App.settings.keyboardHeight = _keyboardFull;
  }

  /// Sends a sticker picked in the panel, which stays open for the next one.
  Future<void> _sendGif(GifPick gif) async {
    final replyId = _replyTo?.i('id');
    try {
      await _c.sendGif(gif, replyToId: replyId);
      if (!mounted) return;
      if (_replyTo != null) setState(() => _replyTo = null);
      _jumpToBottom();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _sendSticker(Json sticker) async {
    final replyId = _replyTo?.i('id');
    try {
      await _c.sendSticker(sticker, replyToId: replyId);
      if (!mounted) return;
      if (_replyTo != null) setState(() => _replyTo = null);
      _jumpToBottom();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  /// Writes the message on its own page with formatting, starting from what is
  /// typed so far, and sends it like any other (as a reply, if one is set).
  Future<void> _openMarkdown() async {
    _focus.unfocus();
    final text = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => MarkdownEditorPage(initial: _input.text, allowAi: _aiHere),
      ),
    );
    if (text == null || text.isEmpty || !mounted) return;
    _input.text = text;
    await _send();
  }

  /// Sends something made on a page or sheet of its own (a location, a poll…),
  /// as a reply if one is set.
  Future<void> _sendMade(Future<void> Function(int? replyToId) send) async {
    try {
      await send(_replyTo?.i('id'));
      if (!mounted) return;
      if (_replyTo != null) setState(() => _replyTo = null);
      _jumpToBottom();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _sendLocation() async {
    _focus.unfocus();
    final chat = _s.chats[widget.chatId] ?? const {};
    final pick = await Navigator.push<LocationPick>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationPage(session: _s, chatId: widget.chatId, allowLive: !_isSecret && !isChannelChat(chat), showMap: !_isSecret),
      ),
    );
    if (pick == null || !mounted) return;
    await _sendMade((reply) => _c.sendLocation(pick.location, livePeriod: pick.livePeriod, replyToId: reply));
  }

  Future<void> _sendContact() async {
    _focus.unfocus();
    final user = await Navigator.push<Json>(context, MaterialPageRoute(builder: (_) => ContactPickerPage(session: _s)));
    if (user == null || !mounted) return;
    await _sendMade((reply) => _c.sendContact(user, replyToId: reply));
  }

  Future<void> _sendPoll() async {
    _focus.unfocus();
    final channel = isChannelChat(_s.chats[widget.chatId] ?? const {});
    final poll = await Navigator.push<Json>(context, MaterialPageRoute(builder: (_) => PollComposerPage(channel: channel)));
    if (poll == null || !mounted) return;
    await _sendMade((reply) => _c.sendContent(poll, replyToId: reply));
  }

  /// Someone (not a bot, not oneself) to give a gift to, paid with Stars.
  bool get _giftable {
    final chat = _s.chats[widget.chatId];
    if (chat == null || _isSecret || isSavedMessages(_s, chat) || !App.settings.shows(Tidied.gifts)) return false;
    return _s.users.users[privateUserId(chat)]?.o('type')?.type == 'userTypeRegular';
  }

  Future<void> _sendGift() async {
    final user = privateUserId(_s.chats[widget.chatId]!);
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GiftPickerPage(session: _s, userId: user),
      ),
    );
  }

  /// A round video message, recorded on a screen over the chat.
  Future<void> _sendVideoNote() async {
    final note = await recordVideoNote(context);
    if (note == null || !mounted) return;
    await _sendMade((reply) => _c.sendVideoNote(note, replyToId: reply));
  }

  Future<void> _sendDice() async {
    final emoji = await showDicePicker(context);
    if (emoji == null || !mounted) return;
    await _sendMade((reply) => _c.sendDice(emoji, replyToId: reply));
  }

  /// Everything else the input bar can do: files, calls, AI replies.
  List<(IconData, String, VoidCallback)> _moreActions() {
    final peer = _callPeer;
    final secret = _isSecret;
    return [
      (Icons.insert_drive_file_outlined, tr('文件'), () => _attach('file')),
      (Icons.radio_button_checked, tr('视频消息'), _sendVideoNote),
      (Icons.location_on_outlined, tr('位置'), _sendLocation),
      (Icons.contact_page_outlined, tr('联系人'), _sendContact),
      // Secret chats have no polls.
      if (!secret) (Icons.poll_outlined, tr('投票'), _sendPoll),
      if (App.settings.shows(Tidied.dice)) (Icons.casino_outlined, tr('骰子'), _sendDice),
      if (_giftable) (Icons.card_giftcard_outlined, tr('礼物'), _sendGift),
      // Mini Apps the user put in the attachment menu.
      if (_c.chat != null && App.settings.shows(Tidied.attachApps))
        for (final bot in attachBotsFor(_s, _c.chat!)) (Icons.widgets_outlined, bot.s('name'), () => _openAttachBot(bot)),
      (Icons.text_format, tr('MD 排版'), _openMarkdown),
      if (peer != 0) (Icons.call_outlined, tr('语音通话'), () => _call(video: false)),
      if (peer != 0 && CallService.instance.videoAvailable) (Icons.videocam_outlined, tr('视频通话'), () => _call(video: true)),
      // Voice chats of groups and channels: join the one going on, or start one.
      if (_isGroupLike && App.settings.shows(Tidied.voiceChats) && (_hasVideoChat || canStartVideoChat(_s, _c.chat)))
        (Icons.graphic_eq, tr('语音聊天'), () => joinOrStartVideoChat(context, _s, widget.chatId)),
      // AI features send chat text to an outside service, so they stay off in secret chats.
      if (_aiHere && _c.messages.isNotEmpty) (Icons.auto_awesome_outlined, tr('AI 回复建议'), _suggestReplies),
      // Summaries and questions about this chat.
      if (_aiHere) (Icons.psychology_alt_outlined, tr('AI 助手'), () => showChatAiSheet(context, _s, widget.chatId)),
    ];
  }

  /// As tall as the keyboard it stands in for (without the home indicator's
  /// strip, which stays under it), so swapping one for the other moves nothing.
  double _panelHeight(BuildContext context) {
    final safe = MediaQuery.viewPaddingOf(context).bottom;
    // Not up yet in this chat: as tall as it was last time.
    final keyboard = _keyboardFull > 0 ? _keyboardFull : App.settings.keyboardHeight;
    return (keyboard > 0 ? keyboard - safe : 260.0).clamp(200.0, 480.0);
  }

  /// The panel's content: the actions in a grid.
  Widget _morePanel(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5), width: 0.5)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
      child: GridView.count(
        crossAxisCount: 4,
        mainAxisSpacing: 14,
        childAspectRatio: 0.85,
        padding: const EdgeInsets.only(bottom: 12),
        children: [
          for (final (icon, label, action) in _moreActions())
            InkWell(
              borderRadius: BorderRadius.circular(Radii.medium),
              onTap: () {
                setState(() => _panel = null);
                action();
              },
              child: Column(
                mainAxisAlignment: MainAxisAlignment.start,
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(Radii.large)),
                    child: Icon(icon, size: 28, color: scheme.onSurface),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    label,
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _call({required bool video}) async {
    final error = await CallService.instance.start(_s, _callPeer, video: video);
    if (error != null && mounted) showSnack(context, error);
  }
}

/// Room under the input bar for the keyboard while it is up, else for the home
/// indicator. The bar's own background fills it, so it carries on behind the
/// keyboard. A widget of its own, so the keyboard sliding redraws only this space
/// on each frame, not the bar.
///
/// The photo, sticker and "more" panels live in this room too, as the keyboard's stand-in: the room
/// is as tall as the keyboard or the panel, whichever is taller right now. So
/// when one replaces the other the bar above stays put — the keyboard slides
/// away over the panel, or up over it — and only opening or closing the panel
/// with the keyboard down moves the bar, gliding.
class _KeyboardRoom extends StatefulWidget {
  const _KeyboardRoom({required this.keyboard, required this.child, this.panel, this.panelHeight = 0, this.keyboardComing = false});

  /// The room to leave, given the keyboard's height right now.
  final double Function(double live) keyboard;
  final Widget child;
  final Widget? panel;
  final double panelHeight;

  /// The panel is closing because the keyboard is on its way: it stays until the
  /// keyboard has risen over it, instead of folding away under it.
  final bool keyboardComing;

  @override
  State<_KeyboardRoom> createState() => _KeyboardRoomState();
}

class _KeyboardRoomState extends State<_KeyboardRoom> with SingleTickerProviderStateMixin {
  late final AnimationController _open = AnimationController(vsync: this, duration: Motion.medium, value: widget.panel == null ? 0 : 1);

  /// The panel last shown, still drawn while it folds away or waits for the keyboard.
  Widget? _last;

  /// Waiting for the keyboard to cover the panel before it goes.
  bool _awaitingKeyboard = false;
  Timer? _giveUp;

  @override
  void didUpdateWidget(_KeyboardRoom old) {
    super.didUpdateWidget(old);
    if ((widget.panel != null) == (old.panel != null)) return;
    _giveUp?.cancel();
    _awaitingKeyboard = false;
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > MediaQuery.viewPaddingOf(context).bottom + 1;
    if (reduceMotion(context)) {
      _open.value = widget.panel == null ? 0 : 1;
    } else if (widget.panel != null && keyboardUp) {
      // Swapped for the keyboard: the panel is there at once, under it, and shows
      // as the keyboard slides away.
      _open.value = 1;
    } else if (widget.panel != null) {
      _open.forward();
    } else if (widget.keyboardComing) {
      // Swapped for the keyboard: hold the room until it is there. A keyboard
      // that does not come (a hardware one) leaves the panel to fold away.
      _awaitingKeyboard = true;
      _giveUp = Timer(const Duration(milliseconds: 700), _stopWaiting);
    } else {
      _open.reverse();
    }
  }

  void _stopWaiting() {
    if (!mounted || !_awaitingKeyboard) return;
    _awaitingKeyboard = false;
    _open.reverse();
  }

  @override
  void dispose() {
    _giveUp?.cancel();
    _open.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.panel != null) _last = widget.panel;
    // The home indicator's strip, the same whether the keyboard is up or not.
    final safe = MediaQuery.viewPaddingOf(context).bottom;
    final live = widget.keyboard(MediaQuery.viewInsetsOf(context).bottom);
    final full = safe + widget.panelHeight;
    if (_awaitingKeyboard && live >= full - 1) {
      // The keyboard now covers the panel: let it go, unseen.
      _awaitingKeyboard = false;
      _giveUp?.cancel();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.panel == null) _open.value = 0;
      });
    }
    return AnimatedBuilder(
      animation: _open,
      builder: (context, _) {
        final t = Motion.curve.transform(_open.value);
        final panelRoom = _open.isDismissed ? 0.0 : safe + widget.panelHeight * t;
        // At rest the floating bar dips into the home indicator's strip, as the
        // tab bar does.
        final rest = safe > 0 ? math.max(safe - 18, 4.0) : 4.0;
        final room = math.max(math.max(live, rest), panelRoom);
        final scheme = Theme.of(context).colorScheme;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            widget.child,
            Container(
              height: room,
              // A panel is a keyboard of its own: solid, with rounded top corners.
              decoration: _open.isDismissed || _last == null
                  ? null
                  : BoxDecoration(
                      color: scheme.surfaceContainer,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(Radii.large + 4)),
                    ),
              clipBehavior: _open.isDismissed || _last == null ? Clip.none : Clip.antiAlias,
              child: _open.isDismissed || _last == null
                  ? null
                  : ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topCenter,
                        minHeight: widget.panelHeight,
                        maxHeight: widget.panelHeight,
                        // Stickers and "more" fade into each other when one replaces the other.
                        child: FadeSwap(
                          alignment: Alignment.topCenter,
                          child: SizedBox.expand(key: _last!.key, child: _last),
                        ),
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}

/// Chat background drawn behind the messages, following the wallpaper setting.
class ChatWallpaper extends StatelessWidget {
  const ChatWallpaper({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // A Telegram chat theme, both sides see: it comes before CCGram's own.
    final themed = ChatThemeBackground.of(context);
    if (themed != null && themed.isNotEmpty) return chatThemeBackdrop(themed);
    return ListenableBuilder(
      listenable: App.settings,
      builder: (context, _) {
        final settings = App.settings;
        switch (settings.wallpaper) {
          case 3 when ChatWallpaperImage.current(settings) != null:
            return RepaintBoundary(
              child: ChatWallpaperPicture(file: ChatWallpaperImage.current(settings)!, blur: settings.wallpaperBlur, dim: settings.wallpaperDim),
            );
          case 1:
            return DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color.alphaBlend(scheme.primary.withValues(alpha: 0.16), scheme.surface),
                    Color.alphaBlend(scheme.tertiary.withValues(alpha: 0.14), scheme.surface),
                  ],
                ),
              ),
            );
          case 2:
            return CustomPaint(
              painter: _DotsPainter(scheme.onSurface.withValues(alpha: 0.07), Color.alphaBlend(scheme.primary.withValues(alpha: 0.06), scheme.surface)),
            );
          default:
            return ColoredBox(color: BubbleColors.of(context).background);
        }
      },
    );
  }
}

/// The user's own picture behind a chat (个性化 (CCGram 特性)): filling the screen, blurred
/// and darkened as chosen, and darkened more at night so the bubbles stand out.
class ChatWallpaperPicture extends StatelessWidget {
  const ChatWallpaperPicture({super.key, required this.file, this.blur = 0, this.dim = 0});

  final File file;

  /// Blur radius, 0–20.
  final double blur;

  /// Black laid over the picture, 0–0.6.
  final double dim;

  @override
  Widget build(BuildContext context) {
    final night = Theme.of(context).brightness == Brightness.dark;
    final shade = (dim + (night ? 0.3 : 0)).clamp(0.0, 0.85);
    final size = MediaQuery.sizeOf(context);
    final ratio = MediaQuery.devicePixelRatioOf(context);
    Widget picture = Image.file(
      file,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      gaplessPlayback: true,
      // Decoded no larger than the screen it fills.
      cacheHeight: (math.max(size.width, size.height) * ratio).round(),
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
    if (blur > 0) {
      picture = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur, tileMode: TileMode.mirror),
        child: picture,
      );
    }
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: Theme.of(context).colorScheme.surface),
          picture,
          if (shade > 0) ColoredBox(color: Colors.black.withValues(alpha: shade)),
        ],
      ),
    );
  }
}

class _DotsPainter extends CustomPainter {
  _DotsPainter(this.dot, this.background);

  final Color dot;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = background);
    final paint = Paint()..color = dot;
    const step = 22.0;
    var row = 0;
    for (var y = step / 2; y < size.height; y += step, row++) {
      for (var x = (row.isEven ? step / 2 : step); x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 1.4, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => old.dot != dot || old.background != background;
}

/// Search inside one chat. Pops with the id of the chosen message.
class ChatSearchPage extends StatefulWidget {
  const ChatSearchPage({super.key, required this.session, required this.chatId, this.initialQuery = '', this.topic});

  final Session session;
  final int chatId;
  final String initialQuery;

  /// In a topic, only its messages are searched.
  final MessageThread? topic;

  @override
  State<ChatSearchPage> createState() => _ChatSearchPageState();
}

class _ChatSearchPageState extends State<ChatSearchPage> {
  late final _controller = TextEditingController(text: widget.initialQuery);
  Timer? _debounce;
  late String _query = widget.initialQuery.trim();
  List<Json> _results = [];
  bool _searching = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
    if (_query.isNotEmpty) _search(_query);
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

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search(String q) async {
    final gen = ++_generation;
    if (q.isEmpty) {
      setState(() => _results = []);
      return;
    }
    setState(() => _searching = true);
    try {
      final t = widget.topic;
      final r = await widget.session.send('searchChatMessages', {
        'chat_id': widget.chatId,
        if (t != null && !t.isGeneral) 'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': t.id},
        'query': q,
        'from_message_id': 0,
        'offset': 0,
        'limit': 50,
      });
      if (gen == _generation && mounted) setState(() => _results = r.l('messages'));
    } catch (_) {
    } finally {
      if (gen == _generation && mounted) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    return Scaffold(
      appBar: FloatingAppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _controller,
          autofocus: widget.initialQuery.isEmpty,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(hintText: tr('在此对话中搜索'), filled: false, border: InputBorder.none),
        ),
        bottom: SearchProgress(_searching),
      ),
      body: _results.isEmpty
          ? CenteredMessage(icon: Icons.search, title: _query.isEmpty ? tr('输入关键词') : (_searching ? tr('搜索中…') : tr('没有找到消息')))
          : ListView.builder(
              itemCount: _results.length,
              itemBuilder: (context, i) {
                final m = _results[i];
                return ListTile(
                  leading: SenderAvatar(session: s, sender: m.o('sender_id'), size: 40),
                  title: Row(
                    children: [
                      Expanded(
                        child: Text(
                          senderName(s, m.o('sender_id')),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(formatListDate(m.i('date')), style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                  subtitle: Text(messagePreview(s, m), maxLines: 2, overflow: TextOverflow.ellipsis),
                  onTap: () => Navigator.pop(context, m.i('id')),
                );
              },
            ),
    );
  }
}

/// Pick a chat (for forwarding). Pops with the chat id.
class ChatPickerPage extends StatefulWidget {
  const ChatPickerPage({super.key, required this.session, required this.title, this.filter});

  final Session session;
  final String title;

  /// Only the chats this lets through.
  final bool Function(Json chat)? filter;

  @override
  State<ChatPickerPage> createState() => _ChatPickerPageState();
}

class _ChatPickerPageState extends State<ChatPickerPage> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    const key = ChatListKey.main();
    return Scaffold(
      appBar: FloatingAppBar(title: Text(widget.title)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.page, 4, Space.page, 8),
            child: TextField(
              decoration: InputDecoration(hintText: tr('搜索'), prefixIcon: Icon(Icons.search), isDense: true),
              onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
            ),
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: s.chats.listListenable(key),
              builder: (context, _) {
                final ids = s.chats.ordered(key).where((id) {
                  final c = s.chats[id];
                  return c != null && (widget.filter?.call(c) ?? true) && (_query.isEmpty || chatTitle(s, c).toLowerCase().contains(_query));
                }).toList();
                return ListView.builder(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  itemCount: ids.length,
                  itemBuilder: (context, i) => ListTile(
                    leading: ChatAvatar(session: s, chatId: ids[i], size: 40),
                    title: Text(chatTitle(s, s.chats[ids[i]]!), maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => Navigator.pop(context, ids[i]),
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

/// What can stand in for the keyboard under the input bar.
enum _Panel { voice, photos, stickers, more, botKeyboard }

/// One photo in the input field, waiting to go out with the text.
class _DraftThumb extends StatelessWidget {
  const _DraftThumb({super.key, required this.media, required this.onTap, required this.onRemove});

  final DraftMedia media;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final picture = media.thumbnail;
    return SizedBox.square(
      dimension: 66,
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onTap: onTap,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: picture == null
                  ? ColoredBox(color: scheme.surfaceContainerHighest)
                  : Image(
                      image: picture,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (context, _, _) => ColoredBox(color: scheme.surfaceContainerHighest),
                    ),
            ),
          ),
          if (media.isVideo)
            const Center(
              child: IgnorePointer(
                child: Icon(
                  Icons.play_circle_fill_rounded,
                  color: Colors.white,
                  size: 26,
                  shadows: [Shadow(blurRadius: 4, color: Colors.black45)],
                ),
              ),
            ),
          Positioned(
            top: 0,
            right: 0,
            child: Semantics(
              button: true,
              label: tr('移除'),
              child: GestureDetector(
                onTap: onRemove,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                    child: const Icon(Icons.close_rounded, size: 14, color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
