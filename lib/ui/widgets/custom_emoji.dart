// Telegram's custom emoji (自定义表情): drawn as the small stickers they are,
// animated or not, in text, reactions, topic icons and next to names.
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/custom_emoji.dart';
import '../../core/session.dart';
import '../../core/settings.dart';
import '../../td/td_json.dart';
import '../chat/message_content.dart';

class CustomEmoji extends StatefulWidget {
  const CustomEmoji({super.key, required this.session, required this.id, required this.size, this.fallback = '', this.color});

  final Session session;
  final int id;
  final double size;

  /// What shows until the emoji is here, and for good if Telegram has none:
  /// the plain emoji it stands for.
  final String fallback;

  /// The colour of the text around it: emoji made to take it (outlines,
  /// marks) are painted in it.
  final Color? color;

  @override
  State<CustomEmoji> createState() => _CustomEmojiState();
}

class _CustomEmojiState extends State<CustomEmoji> {
  Json? _sticker;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CustomEmoji old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) _load();
  }

  void _load() {
    final store = widget.session.customEmoji;
    _sticker = store.cached(widget.id);
    if (_sticker != null) return;
    final id = widget.id;
    store.get(id).then((s) {
      if (mounted && widget.id == id && s != null) setState(() => _sticker = s);
    });
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final sticker = _sticker;
    if (sticker == null) {
      return SizedBox.square(
        dimension: size,
        child: widget.fallback.isEmpty
            ? null
            : Center(
                child: Text(widget.fallback, style: TextStyle(fontSize: size * 0.78, height: 1)),
              ),
      );
    }
    Widget emoji = StickerContent(session: widget.session, sticker: sticker, size: size);
    final color = widget.color;
    if (color != null && (sticker.o('full_type')?.b('needs_repainting') ?? false)) {
      emoji = ColorFiltered(colorFilter: ColorFilter.mode(color, BlendMode.srcIn), child: emoji);
    }
    return SizedBox.square(
      dimension: size,
      child: Center(child: emoji),
    );
  }
}

/// The emoji someone (or a channel) put next to their name, if any.
class EmojiStatusBadge extends StatelessWidget {
  const EmojiStatusBadge({super.key, required this.session, required this.status, this.size = 18, this.padding = const EdgeInsets.only(left: 3)});

  final Session session;

  /// TDLib's `emojiStatus`.
  final Json? status;
  final double size;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final id = emojiStatusEmojiId(status);
    if (id == 0) return const SizedBox.shrink();
    // Listens by itself: the rows it sits in (the chat list's) are kept as built.
    return ListenableBuilder(
      listenable: App.settings,
      builder: (context, _) => !App.settings.shows(Tidied.emojiStatus)
          ? const SizedBox.shrink()
          : Padding(
              padding: padding,
              child: CustomEmoji(session: session, id: id, size: size, color: Theme.of(context).colorScheme.primary),
            ),
    );
  }
}

/// The emoji status of a message's sender (a person, or a channel).
Json? senderEmojiStatus(Session s, Json? sender) => switch (sender?.type) {
  'messageSenderUser' => s.users.users[sender!.i('user_id')]?.o('emoji_status'),
  'messageSenderChat' => s.chats[sender!.i('chat_id')]?.o('emoji_status'),
  _ => null,
};

/// The emoji status shown next to [chat]'s name: the other person's in a
/// private chat, the chat's own otherwise (channels can have one).
Json? chatEmojiStatus(Session s, Json chat) {
  final type = chat.o('type');
  final userId = switch (type?.type) {
    'chatTypePrivate' => type!.i('user_id'),
    'chatTypeSecret' => type!.i('user_id'),
    _ => 0,
  };
  if (userId != 0) return userId == s.users.myId ? null : s.users.users[userId]?.o('emoji_status');
  return chat.o('emoji_status');
}

/// The custom emoji [text] (a `formattedText`) is made of, when it is nothing
/// but one to three of them: such a message shows them big, as stickers.
List<(int, String)>? customEmojiOnly(Json? text) {
  if (text == null) return null;
  final s = text.s('text');
  final entities = [
    for (final e in text.l('entities'))
      if (e.o('type')?.type == 'textEntityTypeCustomEmoji') e,
  ]..sort((a, b) => a.i('offset').compareTo(b.i('offset')));
  if (entities.isEmpty || entities.length > 3) return null;
  var at = 0;
  final found = <(int, String)>[];
  for (final e in entities) {
    final start = e.i('offset'), end = start + e.i('length');
    if (start < at || end > s.length) return null;
    if (s.substring(at, start).trim().isNotEmpty) return null;
    found.add((e.o('type')!.i('custom_emoji_id'), s.substring(start, end)));
    at = end;
  }
  if (s.substring(at).trim().isNotEmpty) return null;
  return found;
}
