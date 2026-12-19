// Bots in the input bar: `@bot query` asks an inline bot (its results show
// above the field, and the one tapped is sent through it), and `/` offers the
// commands of the bots in the chat.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import '../widgets/design.dart';
import '../widgets/td_widgets.dart';
import 'media_viewer.dart';
import 'message_content.dart';
import '../../l10n/l10n.dart';

/// What an inline bot answered, and which of its answers is picked.
class InlinePick {
  const InlinePick(this.queryId, this.result);

  final String queryId;

  /// TDLib's `InlineQueryResult`.
  final Json result;
}

/// Follows the input for `@username query` at its start; when the username is
/// an inline bot, asks it (a moment after typing stops) and holds the answers.
class InlineBotQuery extends ChangeNotifier {
  InlineBotQuery(this.session, this.chatId);

  final Session session;
  final int chatId;

  static final _token = RegExp(r'^@([A-Za-z][A-Za-z0-9_]{2,31})\s(.*)$', dotAll: true);

  /// Bots looked up by username (0: not an inline bot), per account.
  static final _bots = Expando<Map<String, Future<int>>>();

  /// The inline bot being asked, 0 when none.
  int botId = 0;
  String username = '';

  /// What the bot says to type, while nothing is typed yet.
  String placeholder = '';

  String query = '';
  List<Json> results = const [];
  String queryId = '';
  String _next = '';

  /// The bot's button over its results: a chat with it, e.g. to sign in.
  Json? button;
  bool loading = false;

  Timer? _wait;
  int _ticket = 0;

  bool get active => botId != 0;

  /// Photos, GIFs, stickers and videos show as a strip of pictures; the rest as rows.
  bool get gallery =>
      results.isNotEmpty &&
      results.every(
        (r) => const {'inlineQueryResultPhoto', 'inlineQueryResultAnimation', 'inlineQueryResultSticker', 'inlineQueryResultVideo'}.contains(r.type),
      );

  /// The input changed to [text].
  void onText(String text) {
    final m = _token.firstMatch(text);
    if (m == null) return clear();
    final name = m.group(1)!;
    final q = m.group(2)!;
    if (name.toLowerCase() == username.toLowerCase() && botId != 0) {
      if (q == query) return;
      query = q;
      _ask();
      return;
    }
    final ticket = ++_ticket;
    _lookUp(name).then((id) {
      if (ticket != _ticket) return;
      if (id == 0) return clear();
      final type = session.users.users[id]?.o('type');
      botId = id;
      username = name;
      placeholder = type?.s('inline_query_placeholder') ?? '';
      query = q;
      _ask();
    });
  }

  Future<int> _lookUp(String name) {
    final bots = _bots[session] ??= {};
    return bots.putIfAbsent(name.toLowerCase(), () async {
      try {
        final chat = await session.send('searchPublicChat', {'username': name});
        final id = chat.o('type')?.i('user_id') ?? 0;
        final type = session.users.users[id]?.o('type');
        return type?.type == 'userTypeBot' && type!.b('is_inline') ? id : 0;
      } catch (_) {
        return 0;
      }
    });
  }

  void _ask() {
    _wait?.cancel();
    loading = true;
    notifyListeners();
    final ticket = ++_ticket;
    _wait = Timer(const Duration(milliseconds: 350), () => _page(ticket, ''));
  }

  Future<void> _page(int ticket, String offset) async {
    try {
      final r = await session.send('getInlineQueryResults', {'bot_user_id': botId, 'chat_id': chatId, 'user_location': null, 'query': query, 'offset': offset});
      if (ticket != _ticket) return;
      queryId = '${r['inline_query_id']}';
      results = offset.isEmpty ? r.l('results') : [...results, ...r.l('results')];
      _next = r.s('next_offset');
      button = r.o('button');
    } catch (_) {
      if (ticket != _ticket) return;
      if (offset.isEmpty) results = const [];
    }
    loading = false;
    notifyListeners();
  }

  /// The next page of answers, near the end of those shown.
  void more() {
    if (_next.isEmpty || loading) return;
    loading = true;
    final next = _next;
    _next = '';
    _page(_ticket, next);
  }

  void clear() {
    _wait?.cancel();
    _ticket++;
    if (botId == 0 && results.isEmpty) return;
    botId = 0;
    username = '';
    placeholder = '';
    query = '';
    results = const [];
    button = null;
    loading = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }
}

/// The answers of an inline bot, over the input bar.
class InlineResultsPanel extends StatelessWidget {
  const InlineResultsPanel({super.key, required this.query, required this.onPick, required this.onButton});

  final InlineBotQuery query;
  final ValueChanged<InlinePick> onPick;
  final ValueChanged<Json> onButton;

  static Json? _thumb(Json r) {
    final t = switch (r.type) {
      'inlineQueryResultAnimation' => r.o('animation')?.o('thumbnail'),
      'inlineQueryResultVideo' => r.o('video')?.o('thumbnail'),
      'inlineQueryResultDocument' => r.o('document')?.o('thumbnail'),
      'inlineQueryResultAudio' => r.o('audio')?.o('album_cover_thumbnail'),
      'inlineQueryResultGame' => null,
      _ => r.o('thumbnail'),
    };
    final format = t?.o('format')?.type;
    return format == 'thumbnailFormatJpeg' || format == 'thumbnailFormatPng' || format == 'thumbnailFormatWebp' ? t : null;
  }

  static (String, String) _texts(Json r) => switch (r.type) {
    'inlineQueryResultContact' => ('${r.o('contact')?.s('first_name')} ${r.o('contact')?.s('last_name')}'.trim(), '+${r.o('contact')?.s('phone_number')}'),
    'inlineQueryResultVenue' => (r.o('venue')?.s('title') ?? '', r.o('venue')?.s('address') ?? ''),
    'inlineQueryResultGame' => (r.o('game')?.s('title') ?? '', r.o('game')?.s('description') ?? ''),
    'inlineQueryResultAudio' => (r.o('audio')?.s('title') ?? '', r.o('audio')?.s('performer') ?? ''),
    'inlineQueryResultVoiceNote' => (r.s('title'), tr('语音')),
    'inlineQueryResultSticker' => (tr('贴纸'), r.o('sticker')?.s('emoji') ?? ''),
    _ => (r.s('title'), r.s('description')),
  };

  static IconData _icon(Json r) => switch (r.type) {
    'inlineQueryResultLocation' || 'inlineQueryResultVenue' => Icons.location_on_outlined,
    'inlineQueryResultContact' => Icons.person_outline,
    'inlineQueryResultAudio' => Icons.music_note_outlined,
    'inlineQueryResultVoiceNote' => Icons.mic_none,
    'inlineQueryResultDocument' => Icons.insert_drive_file_outlined,
    'inlineQueryResultGame' => Icons.sports_esports_outlined,
    'inlineQueryResultVideo' => Icons.movie_outlined,
    _ => Icons.article_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final s = query.session;
    final results = query.results;
    final button = query.button;
    Widget picture(Json r, double size) {
      if (r.type == 'inlineQueryResultSticker' && r.o('sticker') != null) return StickerContent(session: s, sticker: r.o('sticker')!, size: size);
      if (r.type == 'inlineQueryResultPhoto') {
        return TdImage(session: s, file: pickPhotoSize(r.o('photo'), target: 40000)?.o('photo'), fit: BoxFit.cover);
      }
      final t = _thumb(r);
      if (t != null) {
        return TdFileBuilder(
          session: s,
          file: t.o('file'),
          builder: (context, path, _, _) => path == null ? ColoredBox(color: scheme.surfaceContainerHighest) : Image.file(File(path), fit: BoxFit.cover),
        );
      }
      return ColoredBox(
        color: scheme.surfaceContainerHighest,
        child: Icon(_icon(r), color: scheme.onSurfaceVariant),
      );
    }

    final header = button == null
        ? (query.query.isEmpty && query.placeholder.isNotEmpty
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
                  child: Text(query.placeholder, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
                )
              : null)
        : button.o('type')?.type == 'inlineQueryResultsButtonTypeStartBot'
        ? TextButton(onPressed: () => onButton(button), child: Text(button.s('text')))
        : null;
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.extentAfter < 200) query.more();
        return false;
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?header,
          if (results.isEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: query.loading
                  ? const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
                  : Text(
                      tr('@{bot} 没有给出结果', {'bot': query.username}),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
                    ),
            )
          else if (query.gallery)
            SizedBox(
              height: 96,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                itemCount: results.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (context, i) {
                  final r = results[i];
                  return GestureDetector(
                    key: ValueKey(('inline', r.s('id'))),
                    onTap: () => onPick(InlinePick(query.queryId, r)),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(Radii.small),
                      child: SizedBox(width: 84, height: 84, child: picture(r, 84)),
                    ),
                  );
                },
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView.builder(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: results.length,
                itemBuilder: (context, i) {
                  final r = results[i];
                  final (title, subtitle) = _texts(r);
                  return ListTile(
                    key: ValueKey(('inline', r.s('id'))),
                    dense: true,
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(Radii.small),
                      child: SizedBox(width: 40, height: 40, child: picture(r, 40)),
                    ),
                    title: Text(title.isEmpty ? subtitle : title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: title.isEmpty || subtitle.isEmpty ? null : Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
                    onTap: () => onPick(InlinePick(query.queryId, r)),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// A command of a bot in the chat.
typedef BotCommand = ({int botId, String command, String description});

/// The commands of the bots in [chat]: of the bot itself in a chat with one, of
/// those in it in a group (once their info is loaded).
List<BotCommand> botCommandsIn(Session s, Json chat) {
  final type = chat.o('type');
  final List<Json> sets;
  switch (type?.type) {
    case 'chatTypePrivate':
      final id = type!.i('user_id');
      final commands = s.users.userFull[id]?.o('bot_info')?.l('commands') ?? const <Json>[];
      return [for (final c in commands) (botId: id, command: c.s('command'), description: c.s('description'))];
    case 'chatTypeSupergroup':
      sets = s.users.supergroupFull[type!.i('supergroup_id')]?.l('bot_commands') ?? const [];
    case 'chatTypeBasicGroup':
      sets = s.users.basicGroupFull[type!.i('basic_group_id')]?.l('bot_commands') ?? const [];
    default:
      return const [];
  }
  return [
    for (final set in sets)
      for (final c in set.l('commands')) (botId: set.i('bot_user_id'), command: c.s('command'), description: c.s('description')),
  ];
}

/// What to send for [c]: in a group, addressed to its bot.
String commandText(Session s, Json chat, BotCommand c) {
  if (isPrivateChat(chat)) return '/${c.command}';
  final name = usernameOf(s.users.users[c.botId]);
  return name == null ? '/${c.command}' : '/${c.command}@$name';
}

/// The commands, as rows to pick from.
class BotCommandList extends StatelessWidget {
  const BotCommandList({super.key, required this.session, required this.commands, required this.onPick, this.showBots = false});

  final Session session;
  final List<BotCommand> commands;
  final ValueChanged<BotCommand> onPick;

  /// With the bot's picture by each, where there are several bots.
  final bool showBots;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListView.builder(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      itemCount: commands.length,
      itemBuilder: (context, i) {
        final c = commands[i];
        return ListTile(
          dense: true,
          leading: showBots ? UserAvatar(session: session, userId: c.botId, size: 30) : null,
          title: Text('/${c.command}', style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: c.description.isEmpty
              ? null
              : Text(
                  c.description,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
          onTap: () => onPick(c),
        );
      },
    );
  }
}

/// Every command of the chat's bots, to pick one. Null when dismissed.
Future<BotCommand?> showBotCommands(BuildContext context, Session session, List<BotCommand> commands) => showModalBottomSheet<BotCommand>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(tr('机器人命令'), style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Flexible(
            child: BotCommandList(
              session: session,
              commands: commands,
              showBots: commands.map((c) => c.botId).toSet().length > 1,
              onPick: (c) => Navigator.pop(context, c),
            ),
          ),
        ],
      ),
    ),
  ),
);
