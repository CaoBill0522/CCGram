// Opening Mini Apps (小程序): from a button under a message or in the bot's
// keyboard, the bot's menu button, its profile, a link, or the attachment
// menu. TDLib answers with the page to load, carrying what the app may know of
// the user; MiniAppPage shows it.
import 'package:flutter/material.dart';

import '../../core/extras.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../chat/chat_page.dart';
import '../home/chat_list.dart';
import '../widgets/td_widgets.dart';
import 'mini_app_page.dart';
import '../../l10n/l10n.dart';

/// Where a Mini App was opened from; TDLib has a different call for each.
enum MiniAppSource {
  /// A button under a message (openWebApp).
  inlineButton,

  /// A button of the bot's keyboard (getWebAppUrl); the app may send data back.
  keyboardButton,

  /// The bot's menu button beside the message box (openWebApp).
  menuButton,

  /// The button over an inline bot's answers (getWebAppUrl).
  inlineResults,

  /// The attachment menu (openWebApp).
  attachMenu,

  /// The bot's main app, from its profile or a link (getMainWebApp).
  main,

  /// t.me/bot/app (searchWebApp, getWebAppLinkUrl).
  link,
}

/// The app's colours as Mini Apps take them: as TDLib's `themeParameters` and
/// as the app's theme_params.
class MiniAppTheme {
  MiniAppTheme(ColorScheme s)
    : bg = s.surface,
      secondaryBg = s.brightness == Brightness.dark ? s.surfaceContainerLowest : s.surfaceContainer,
      sectionBg = s.brightness == Brightness.dark ? s.surfaceContainerLow : s.surface,
      text = s.onSurface,
      hint = s.onSurfaceVariant,
      link = s.primary,
      button = s.primary,
      buttonText = s.onPrimary,
      separator = s.outlineVariant,
      destructive = s.error;

  final Color bg, secondaryBg, sectionBg, text, hint, link, button, buttonText, separator, destructive;

  static int _rgb(Color c) => c.toARGB32() & 0xFFFFFF;

  static String hex(Color c) => '#${_rgb(c).toRadixString(16).padLeft(6, '0')}';

  Map<String, Color> get _colors => {
    'bg_color': bg,
    'secondary_bg_color': secondaryBg,
    'header_bg_color': bg,
    'bottom_bar_bg_color': bg,
    'section_bg_color': sectionBg,
    'section_separator_color': separator,
    'text_color': text,
    'accent_text_color': link,
    'section_header_text_color': hint,
    'subtitle_text_color': hint,
    'destructive_text_color': destructive,
    'hint_color': hint,
    'link_color': link,
    'button_color': button,
    'button_text_color': buttonText,
  };

  /// A colour of the theme by its name in theme_params (bg_color…).
  Color? named(String key) => _colors[key];

  Map<String, String> toWeb() => {for (final e in _colors.entries) e.key: hex(e.value)};

  Json toTd() => {
    '@type': 'themeParameters',
    'background_color': _rgb(bg),
    'secondary_background_color': _rgb(secondaryBg),
    'header_background_color': _rgb(bg),
    'bottom_bar_background_color': _rgb(bg),
    'section_background_color': _rgb(sectionBg),
    'section_separator_color': _rgb(separator),
    'text_color': _rgb(text),
    'accent_text_color': _rgb(link),
    'section_header_text_color': _rgb(hint),
    'subtitle_text_color': _rgb(hint),
    'destructive_text_color': _rgb(destructive),
    'hint_color': _rgb(hint),
    'link_color': _rgb(link),
    'button_color': _rgb(button),
    'button_text_color': _rgb(buttonText),
  };
}

/// Opens [botId]'s Mini App from [source]. [url] is the button's or menu's;
/// [chatId] the chat it was opened in, 0 for none. [onInlineQuery] puts
/// "@bot query" in that chat's message box; [onLink] opens Telegram links the
/// app leads to.
Future<void> openMiniApp(
  BuildContext context,
  Session session, {
  required int botId,
  required MiniAppSource source,
  int chatId = 0,
  String url = '',
  String? buttonText,
  String startParameter = '',
  String shortName = '',
  Json? mode,
  int replyToId = 0,
  void Function(String text)? onInlineQuery,
  Future<void> Function(String url)? onLink,
}) async {
  final chat = session.chats[chatId];
  if (chat != null && isSecretChat(chat)) {
    showSnack(context, tr('私密聊天里不能打开小程序'));
    return;
  }
  if (session.users.users[botId] == null) {
    try {
      await session.send('getUser', {'user_id': botId});
    } catch (_) {}
    if (!context.mounted) return;
  }
  // A link: TDLib says what the app is, and whether to ask first.
  Json? found;
  if (source == MiniAppSource.link) {
    try {
      found = await session.send('searchWebApp', {'bot_user_id': botId, 'web_app_short_name': shortName});
    } catch (e) {
      if (context.mounted) showSnack(context, describeError(e));
      return;
    }
    if (!context.mounted) return;
  }
  var allowWrite = false;
  if (!Extras.instance.miniAppAllowed(botId) || (found != null && !found.b('skip_confirmation'))) {
    final answer = await _confirmOpen(context, session, botId, found);
    if (answer == null || !context.mounted) return;
    allowWrite = answer;
    Extras.instance.allowMiniApp(botId);
  }
  final params = {
    '@type': 'webAppOpenParameters',
    'theme': MiniAppTheme(Theme.of(context).colorScheme).toTd(),
    'application_name': 'CCGram',
    'mode': mode ?? {'@type': 'webAppOpenModeFullSize'},
  };
  final fullscreen = mode?.type == 'webAppOpenModeFullScreen';
  final MiniAppLaunch launch;
  try {
    switch (source) {
      case MiniAppSource.inlineButton || MiniAppSource.menuButton || MiniAppSource.attachMenu:
        final info = await session.send('openWebApp', {
          'chat_id': chatId,
          'bot_user_id': botId,
          'url': url,
          'topic_id': null,
          'reply_to': replyToId == 0 ? null : {'@type': 'inputMessageReplyToMessage', 'message_id': replyToId},
          'parameters': params,
        });
        launch = MiniAppLaunch.of(botId, info.o('url'), chatId: chatId, launchId: info.i('launch_id'), fullscreen: fullscreen);
      case MiniAppSource.keyboardButton || MiniAppSource.inlineResults:
        final u = await session.send('getWebAppUrl', {'bot_user_id': botId, 'url': url, 'parameters': params});
        launch = MiniAppLaunch.of(botId, u, chatId: chatId, buttonText: buttonText, fullscreen: fullscreen);
      case MiniAppSource.main:
        final m = await session.send('getMainWebApp', {'chat_id': chatId, 'bot_user_id': botId, 'start_parameter': startParameter, 'parameters': params});
        launch = MiniAppLaunch.of(botId, m.o('url'), chatId: chatId, fullscreen: m.o('mode')?.type == 'webAppOpenModeFullScreen');
      case MiniAppSource.link:
        final u = await session.send('getWebAppLinkUrl', {
          'chat_id': chatId,
          'bot_user_id': botId,
          'web_app_short_name': shortName,
          'start_parameter': startParameter,
          'allow_write_access': allowWrite,
          'parameters': params,
        });
        launch = MiniAppLaunch.of(botId, u, chatId: chatId, fullscreen: fullscreen, title: found?.o('web_app')?.s('title') ?? '');
    }
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
    return;
  }
  if (!context.mounted) {
    if (launch.launchId != 0) session.post('closeWebApp', {'web_app_launch_id': launch.launchId});
    return;
  }
  await Navigator.push(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => MiniAppPage(session: session, launch: launch, onInlineQuery: onInlineQuery, onLink: onLink),
    ),
  );
}

/// Asks before a bot's first Mini App: it is someone else's page, and learns
/// who the user is. Null when not to open; else whether the bot may write to
/// the user (asked only when the app wants it).
Future<bool?> _confirmOpen(BuildContext context, Session session, int botId, Json? found) {
  final name = userDisplayName(session.users.users[botId]);
  final askWrite = found?.b('request_write_access') ?? false;
  var allowWrite = askWrite;
  final title = found?.o('web_app')?.s('title') ?? '';
  return showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialog) => AlertDialog(
        title: Text(title.isNotEmpty ? tr('打开「{app}」？', {'app': title}) : tr('打开 {bot} 的小程序？', {'bot': name})),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('小程序是第三方做的网页，不是 Telegram 官方的。打开后，{bot} 会知道你的名字、用户名、语言和主题颜色。', {'bot': name})),
            if (askWrite)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: allowWrite,
                title: Text(tr('允许机器人给我发消息')),
                onChanged: (v) => setDialog(() => allowWrite = v ?? false),
              ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
          TextButton(onPressed: () => Navigator.pop(context, allowWrite), child: Text(tr('打开'))),
        ],
      ),
    ),
  );
}

/// The bot's user id from its username; 0 (after saying why) when there is no such bot.
Future<int> _botByName(BuildContext context, Session session, String username) async {
  try {
    final chat = await session.send('searchPublicChat', {'username': username});
    final id = privateUserId(chat);
    if (session.users.users[id]?.o('type')?.type == 'userTypeBot') return id;
  } catch (_) {}
  if (context.mounted) showSnack(context, tr('找不到机器人 @{name}', {'name': username}));
  return 0;
}

/// Opens [link] when it leads to a Mini App (t.me/bot/app, t.me/bot?startapp,
/// an attachment menu bot). False when it is some other link.
Future<bool> openMiniAppLink(
  BuildContext context,
  Session session,
  String link, {
  int chatId = 0,
  void Function(String text)? onInlineQuery,
  Future<void> Function(String url)? onLink,
}) async {
  final Json type;
  try {
    type = await session.send('getInternalLinkType', {'link': link});
  } catch (_) {
    return false;
  }
  if (!context.mounted) return true;
  switch (type.type) {
    case 'internalLinkTypeWebApp':
      final bot = await _botByName(context, session, type.s('bot_username'));
      if (bot == 0 || !context.mounted) return true;
      await openMiniApp(
        context,
        session,
        botId: bot,
        source: MiniAppSource.link,
        chatId: chatId,
        shortName: type.s('web_app_short_name'),
        startParameter: type.s('start_parameter'),
        mode: type.o('mode'),
        onInlineQuery: onInlineQuery,
        onLink: onLink,
      );
      return true;
    case 'internalLinkTypeMainWebApp':
      final bot = await _botByName(context, session, type.s('bot_username'));
      if (bot == 0 || !context.mounted) return true;
      await openMiniApp(
        context,
        session,
        botId: bot,
        source: MiniAppSource.main,
        chatId: chatId,
        startParameter: type.s('start_parameter'),
        mode: type.o('mode'),
        onInlineQuery: onInlineQuery,
        onLink: onLink,
      );
      return true;
    case 'internalLinkTypeAttachmentMenuBot':
      final bot = await _botByName(context, session, type.s('bot_username'));
      if (bot == 0 || !context.mounted) return true;
      if (!await _ensureInAttachMenu(context, session, bot) || !context.mounted) return true;
      await openMiniApp(
        context,
        session,
        botId: bot,
        source: MiniAppSource.attachMenu,
        chatId: chatId,
        url: type.s('url'),
        onInlineQuery: onInlineQuery,
        onLink: onLink,
      );
      return true;
  }
  return false;
}

/// Adds [botId] to the attachment menu when it is not there, if the user agrees.
Future<bool> _ensureInAttachMenu(BuildContext context, Session session, int botId) async {
  final Json bot;
  try {
    bot = await session.send('getAttachmentMenuBot', {'bot_user_id': botId});
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
    return false;
  }
  if (bot.b('is_added')) return true;
  if (!context.mounted) return false;
  final ok = await confirm(context, tr('把 {bot} 加到附件菜单？', {'bot': bot.s('name')}), message: tr('加上后，它会出现在聊天的「更多」里。小程序是第三方做的网页，不是 Telegram 官方的。'), ok: tr('添加'));
  if (!ok) return false;
  try {
    await session.send('toggleBotIsAddedToAttachmentMenu', {'bot_user_id': botId, 'is_added': true, 'allow_write_access': bot.b('request_write_access')});
    return true;
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
    return false;
  }
}

/// The attachment menu's Mini Apps that work in [chat].
List<Json> attachBotsFor(Session session, Json chat) {
  if (isSecretChat(chat)) return const [];
  final user = session.users.users[privateUserId(chat)];
  bool fits(Json b) => switch (chat.o('type')?.type) {
    'chatTypePrivate' when isSavedMessages(session, chat) => b.b('supports_self_chat'),
    'chatTypePrivate' when user?.o('type')?.type == 'userTypeBot' => b.b('supports_bot_chats'),
    'chatTypePrivate' => b.b('supports_user_chats'),
    'chatTypeBasicGroup' => b.b('supports_group_chats'),
    'chatTypeSupergroup' => isChannelChat(chat) ? b.b('supports_channel_chats') : b.b('supports_group_chats'),
    _ => false,
  };
  return [
    for (final b in session.miniApps.attachBots)
      if (b.b('show_in_attachment_menu') && fits(b)) b,
  ];
}

/// Opens the chat with [botId] (from a Mini App's menu or profile).
Future<void> openBotChat(BuildContext context, Session session, int botId) async {
  try {
    final chat = await session.send('createPrivateChat', {'user_id': botId, 'force': false});
    if (context.mounted) openChat(context, session, chat.i('id'));
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
  }
}

/// Whether a bot's message may go to [chat], by TDLib's `targetChatTypes`
/// (null: any).
bool chatFits(Session session, Json chat, Json? types) {
  if (isSecretChat(chat)) return false;
  bool allows(String key) => types == null || types.b(key);
  return switch (chat.o('type')?.type) {
    'chatTypePrivate' => allows(session.users.users[privateUserId(chat)]?.o('type')?.type == 'userTypeBot' ? 'allow_bot_chats' : 'allow_user_chats'),
    'chatTypeBasicGroup' => allows('allow_group_chats'),
    'chatTypeSupergroup' => allows(isChannelChat(chat) ? 'allow_channel_chats' : 'allow_group_chats'),
    _ => false,
  };
}

/// Opens a chat the user picks among [types], with [text] ("@bot query") in
/// its message box for the inline bot to answer.
Future<void> switchInlineToChosenChat(BuildContext context, Session session, String text, Json? types) async {
  final chatId = await Navigator.push<int>(
    context,
    MaterialPageRoute(
      builder: (_) => ChatPickerPage(session: session, title: tr('选择对话'), filter: (c) => chatFits(session, c, types)),
    ),
  );
  if (chatId == null || !context.mounted) return;
  await Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => ChatPage(session: session, chatId: chatId, text: text),
    ),
  );
}
