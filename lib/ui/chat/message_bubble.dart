import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../addons.dart';
import '../../app.dart';
import '../../core/ad_filter.dart';
import '../../core/content_restrictions.dart';
import '../../core/calls.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/settings.dart';
import '../../td/td_json.dart';
import '../payments/checkout_page.dart';
import '../widgets/custom_emoji.dart';
import '../widgets/formatted_text.dart';
import '../widgets/sensitive_cover.dart';
import '../home/chat_list.dart';
import '../mini_apps/mini_apps.dart';
import '../settings/two_step_page.dart';
import '../widgets/td_widgets.dart';
import 'chat_controller.dart';
import 'forum_topics_page.dart';
import 'media_viewer.dart';
import 'message_content.dart';
import 'message_effects.dart';
import 'message_menu.dart';
import 'stars.dart';
import 'video_note_recorder.dart';
import 'sticker_sets.dart';
import 'bubble_parts.dart';
import '../widgets/design.dart';
import '../widgets/motion.dart';
import '../../l10n/l10n.dart';

/// Dates and service messages in the middle of a chat: plain grey text, as in
/// WeChat. On a patterned wallpaper it sits on a faint pill to stay readable.
class CenterPill extends StatelessWidget {
  const CenterPill({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final plain = App.settings.wallpaper == 0;
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 24),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: plain ? null : BoxDecoration(color: scheme.surface.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(Radii.small)),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
        ),
      ),
    );
  }
}

/// The theme inside sent bubbles, made once for each app theme.
final _outgoingTheme = Expando<ThemeData>();

class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.session,
    required this.controller,
    required this.message,
    required this.isGroup,
    required this.showSender,
    required this.showAvatar,
    required this.flash,
    required this.onReplyTap,
    required this.onLongPress,
    required this.onTextTap,
    required this.onSenderTap,
    this.album,
    this.onComments,
  });

  final Session session;
  final ChatController controller;
  final Json message;

  /// When [message] is part of an album: every message of it, oldest first. The
  /// bubble then shows them as one grid, with [message]'s caption and footer.
  final List<Json>? album;

  /// Group chats show avatars and sender names for incoming messages.
  final bool isGroup;
  final bool showSender;
  final bool showAvatar;

  /// Briefly tint the row (after jumping to it).
  final bool flash;
  final void Function(int messageId) onReplyTap;

  /// Holding the bubble lifts it out for its menu.
  final void Function(MessageLift lift) onLongPress;
  final void Function(TextTap tap) onTextTap;
  final void Function(Json sender) onSenderTap;

  /// For a channel post that takes comments: opens them, given the message
  /// that has them (for an album, the member that does).
  final void Function(Json post)? onComments;

  static const _bareTypes = {'messageSticker', 'messageAnimatedEmoji', 'messageDice', 'messageVideoNote'};
  static const _mediaTypes = {'messagePhoto', 'messageVideo', 'messageAnimation'};

  @override
  Widget build(BuildContext context) {
    if (serviceText(session, message) != null) {
      // "X joined", "X changed the title": follows X's name as it changes.
      final pill = ListenableBuilder(
        listenable: senderListenable(session, message.o('sender_id')),
        builder: (context, _) => CenterPill(text: serviceText(session, message) ?? ''),
      );
      if (message.o('content')?.type != 'messagePaymentSuccessful') return pill;
      // A payment: its receipt.
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => showPaymentReceipt(context, session, message.i('chat_id'), message.i('id')),
        child: pill,
      );
    }

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final settings = App.settings;
    final content = message.o('content') ?? const <String, dynamic>{};
    final type = content.type;
    final outgoing = message.b('is_outgoing') && !message.b('is_channel_post');
    final incomingGroup = isGroup && !outgoing;
    // 个性化 (CCGram 特性): as in WeChat, an avatar beside every message on both sides (not in channels).
    final beside = settings.avatarsBeside && !message.b('is_channel_post');
    final avatarSize = beside ? 38.0 : 34.0;
    final avatarRoom = beside || incomingGroup ? avatarSize + 6 : 0.0;
    final tailed = settings.bubbleTail;
    final screen = MediaQuery.sizeOf(context).width;
    final maxWidth = math.min(screen * 0.78 - avatarRoom - (tailed ? BubbleTail.width : 0), 460.0);
    // Not to be shown in iOS apps: Telegram's reason stands in for the message.
    final restriction = messageRestriction(session, message);
    // One to three custom emoji and nothing else: big, as stickers are.
    final bigEmoji = type == 'messageText' && content.o('link_preview') == null ? customEmojiOnly(content.o('text')) : null;
    final bare = (_bareTypes.contains(type) || bigEmoji != null) && restriction == null;
    final bubbles = BubbleColors.of(context);
    final fg = outgoing ? bubbles.onOutgoing : bubbles.onIncoming;
    final bubbleColor = outgoing ? bubbles.outgoing : bubbles.incoming;
    // Links and the "forwarded from" line: a muted blue, darker or lighter where the
    // sent bubble's colour would swallow it.
    final accent = outgoing ? bubbles.outgoingLink : bubbles.link;
    final radius = settings.bubbleRadius;
    final textStyle = TextStyle(color: fg, fontSize: settings.messageTextSize, height: 1.32);
    final id = message.i('id');

    final formatted = contentFormattedText(content);
    final text = formatted?.s('text') ?? '';
    // A paid post in a channel (CCGram 特性), or a message with a blocked keyword:
    // folded into one line until tapped.
    final paidPost = settings.foldChannelAds && message.b('is_channel_post') && !message.b('is_outgoing') && looksLikeAd(text);
    final blocked = restriction == null && !outgoing && (paidPost || settings.matchesBlock(text)) && !controller.revealedBlocked.contains(id);
    final hidden = blocked || restriction != null;

    // ---- media on top (edge to edge) ----
    Widget? media;
    double? fixedWidth;
    if (album != null && !hidden) {
      fixedWidth = maxWidth;
      final sensitive = album!.firstWhere((m) => isSensitive(session, m), orElse: () => message);
      media = SensitiveCover(
        session: session,
        message: sensitive,
        child: AlbumGrid(session: session, items: album!, width: maxWidth),
      );
    } else if (_mediaTypes.contains(type) && !hidden) {
      final Size box;
      final Widget child;
      if (type == 'messagePhoto') {
        final size = pickPhotoSize(content.o('photo'), target: 800);
        box = mediaSize(size?.i('width') ?? 0, size?.i('height') ?? 0, maxWidth);
        child = PhotoContent(session: session, message: message, content: content, maxWidth: maxWidth, heroTag: ('photo', message.i('chat_id'), id));
      } else if (type == 'messageAnimation') {
        final obj = content.o('animation') ?? const <String, dynamic>{};
        box = mediaSize(obj.i('width'), obj.i('height'), maxWidth);
        child = GifContent(session: session, animation: obj, maxWidth: maxWidth);
      } else {
        final obj = content.o('video') ?? const <String, dynamic>{};
        box = mediaSize(obj.i('width'), obj.i('height'), maxWidth);
        child = VideoContent(session: session, media: obj, fileKey: 'video', maxWidth: maxWidth, message: message);
      }
      fixedWidth = box.width;
      media = SizedBox(
        width: box.width,
        height: box.height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            SensitiveCover(session: session, message: message, child: child),
            UploadOverlay(session: session, message: message),
          ],
        ),
      );
    }

    final footer = _Footer(
      session: session,
      controller: controller,
      message: message,
      color: fg.withValues(alpha: outgoing ? 0.72 : 0.55),
      outgoing: outgoing,
    );

    final children = <Widget>[];
    // 个性化 (CCGram 特性): the time and read state under or beside the bubble, the
    // quoted message above or below it, and the sender's name over it. Stickers
    // and round videos keep theirs.
    final metaPlace = bare ? 0 : settings.metaPlace.clamp(0, 2);
    final metaOutside = metaPlace != 0;
    final quoteAt = bare ? 0 : settings.replyQuote;
    final nameOutside = settings.nameOutside && !bare;
    Widget? quote;
    Widget? nameLabel;

    if (showSender && incomingGroup && nameOutside) {
      final sender = message.o('sender_id');
      nameLabel = GestureDetector(
        onTap: sender == null ? null : () => onSenderTap(sender),
        child: OutsideLabel(
          backdrop: settings.nameBackdrop,
          child: ListenableBuilder(
            listenable: senderListenable(session, sender),
            builder: (context, _) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    senderName(session, sender),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: settings.colorfulNames ? avatarColor(senderIdOf(sender)) : scheme.onSurfaceVariant,
                      fontWeight: settings.colorfulNames ? FontWeight.w600 : FontWeight.w400,
                      fontSize: 12.5,
                    ),
                  ),
                ),
                EmojiStatusBadge(session: session, status: senderEmojiStatus(session, sender), size: 14),
              ],
            ),
          ),
        ),
      );
    } else if (showSender && incomingGroup) {
      final sender = message.o('sender_id');
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
          child: GestureDetector(
            onTap: sender == null ? null : () => onSenderTap(sender),
            child: ListenableBuilder(
              listenable: senderListenable(session, sender),
              builder: (context, _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      senderName(session, sender),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: settings.colorfulNames ? avatarColor(senderIdOf(sender)) : accent, fontWeight: FontWeight.w600, fontSize: 13.5),
                    ),
                  ),
                  EmojiStatusBadge(session: session, status: senderEmojiStatus(session, sender), size: 16),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // A group with topics seen as one stream: which topic each message is in.
    if (controller.thread == null && isForumChat(session, controller.chat)) {
      children.add(
        Padding(
          padding: EdgeInsets.fromLTRB(10, children.isEmpty ? 6 : 1, 10, 0),
          child: TopicLabel(session: session, message: message, color: accent),
        ),
      );
    }

    final forward = message.o('forward_info');
    // The post comments answer: its channel's name above it says where it is from.
    final startsThread = controller.thread?.isStarter(message.i('id')) ?? false;
    if (forward != null && !startsThread) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 5, 10, 0),
          child: ListenableBuilder(
            listenable: originListenable(session, forward.o('origin')),
            builder: (context, _) => Text(
              tr('转发自 {originName}', {'originName': _originName(forward.o('origin'))}),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: accent, fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
        ),
      );
    }

    final reply = message.o('reply_to');
    // In comments, every comment answers the post: only answers to other comments say what they answer.
    final answersPost = reply != null && reply.i('chat_id') == message.i('chat_id') && (controller.thread?.isStarter(reply.i('message_id')) ?? false);
    if (reply != null && reply.type == 'messageReplyToMessage' && !answersPost && quoteAt != 0) {
      quote = ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: _ReplyPreview(session: session, controller: controller, reply: reply, fg: fg, onTap: onReplyTap, outside: true),
      );
    } else if (reply != null && reply.type == 'messageReplyToMessage' && !answersPost) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
          child: _ReplyPreview(
            session: session,
            controller: controller,
            reply: reply,
            fg: fg,
            accent: outgoing ? quoteAccentOn(bubbleColor, fg) : Theme.of(context).colorScheme.primary,
            onTap: onReplyTap,
          ),
        ),
      );
    }

    if (restriction != null) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(Icons.block, size: 16, color: fg.withValues(alpha: 0.6)),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(restriction, style: TextStyle(color: fg.withValues(alpha: 0.6), fontSize: 14)),
              ),
            ],
          ),
        ),
      );
    }
    if (hidden) {
      if (blocked) {
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
            child: GestureDetector(
              onTap: () => controller.reveal(id),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.visibility_off_outlined, size: 16, color: fg.withValues(alpha: 0.6)),
                  const SizedBox(width: 6),
                  Text(paidPost ? tr('已折叠推广 · 点击显示') : tr('已按关键词折叠 · 点击显示'), style: TextStyle(color: fg.withValues(alpha: 0.6), fontSize: 14)),
                ],
              ),
            ),
          ),
        );
      }
      if (!metaOutside) {
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 5),
            child: Align(alignment: Alignment.centerRight, child: footer),
          ),
        );
      }
    } else {
      // Outside the bubble, the footer counts as placed.
      var footerPlaced = metaOutside;

      if (media != null) {
        final onTop = children.isEmpty;
        final captionless = text.isEmpty;
        children.add(
          Padding(
            padding: EdgeInsets.only(top: onTop ? 0 : 6),
            child: Stack(
              children: [
                media,
                if (captionless && !metaOutside)
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: _MediaPill(
                      child: _Footer(session: session, controller: controller, message: message, color: Colors.white, outgoing: outgoing),
                    ),
                  ),
              ],
            ),
          ),
        );
        footerPlaced = footerPlaced || captionless;
      } else if (!bare) {
        final special = _special(context, content, type, fg, maxWidth - 20);
        if (special != null) children.add(Padding(padding: const EdgeInsets.fromLTRB(10, 8, 10, 2), child: special));
      }

      if (text.isNotEmpty && type != 'messagePoll' && type != 'messageAnimatedEmoji' && bigEmoji == null) {
        footerPlaced = true;
        children.add(
          Padding(
            padding: EdgeInsets.fromLTRB(10, children.isEmpty ? 7 : 5, 10, 6),
            child: Builder(
              builder: (context) {
                final view = FormattedTextView(
                  session: session,
                  text: formatted,
                  style: textStyle,
                  linkColor: accent,
                  onTap: onTextTap,
                  highlight: settings.highlightKeywords,
                );
                return metaOutside ? view : TextWithMeta(text: view, meta: footer);
              },
            ),
          ),
        );
      }

      final preview = type == 'messageText' ? content.o('link_preview') : null;
      if (preview != null) {
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
            child: LinkPreviewContent(session: session, preview: preview, fg: fg, maxWidth: fixedWidth ?? maxWidth, onOpen: (url) => onTextTap(UrlTap(url))),
          ),
        );
      }

      final translation = controller.translations[id];
      if (translation != null || controller.translating.contains(id)) {
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
            child: Container(
              padding: const EdgeInsets.only(top: 6),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: fg.withValues(alpha: 0.15))),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 3, right: 5),
                    child: Icon(Icons.translate, size: 14, color: accent),
                  ),
                  Flexible(
                    child: Text(
                      translation ?? tr('翻译中…'),
                      style: textStyle.copyWith(color: fg.withValues(alpha: translation == null ? 0.5 : 0.92)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }

      final reactions = message.o('interaction_info')?.o('reactions')?.l('reactions') ?? const <Json>[];
      // Noted even with none, so the first one added is known to be new.
      if (reactions.isEmpty) controller.freshReactions(message, const []);
      if (reactions.isNotEmpty && !bare) {
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: _Reactions(controller: controller, message: message, outgoing: outgoing),
          ),
        );
      }

      if (!footerPlaced && !bare) {
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 5),
            child: Align(alignment: Alignment.centerRight, child: footer),
          ),
        );
      }

      // A channel post's comments, at the very bottom, as in Telegram.
      final commented = onComments == null ? null : [message, ...?album].where((m) => m.o('interaction_info')?.o('reply_info') != null).firstOrNull;
      if (commented != null && !bare) {
        children.add(_CommentsRow(session: session, post: commented, fg: fg, accent: accent, ring: bubbleColor, onTap: () => onComments!(commented)));
      }
    }

    // The avatar centred on the gap under the name or a quote over the bubble (头像对齐).
    final seamed = beside && settings.avatarSeam && (nameLabel != null || (quote != null && quoteAt == 1));
    Widget bubble;
    if (bare) {
      bubble = _bare(context, content, type, fg, maxWidth, footer, children);
    } else {
      final column = Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: children);
      // When what is in it changes (an edit, a reaction, a link's preview coming
      // in), the bubble grows or shrinks to it rather than jumping.
      final growing = AnimatedSize(
        duration: reduceMotion(context) ? Duration.zero : Motion.medium,
        curve: Motion.curve,
        alignment: Alignment.topCenter,
        child: column,
      );
      // A tail (个性化 (CCGram 特性)) points at the avatar beside the message, near its top, or
      // else sits at the bottom of the last message in a run. Not on the side of a
      // picture with nothing under it.
      final tail = !tailed
          ? null
          : beside
          ? (media == null ? BubbleTail(color: bubbleColor, outgoing: outgoing, top: true, offset: seamed ? seamTailOffset : BubbleTail.topOffset) : null)
          : (showAvatar && (media == null || text.isNotEmpty) ? BubbleTail(color: bubbleColor, outgoing: outgoing, top: false) : null);
      bubble = ClipPath(
        clipper: ShapeBorderClipper(
          shape: BubbleShape(
            radius: radius,
            outgoing: outgoing,
            tail: tail == null ? TailAt.none : (beside ? TailAt.top : TailAt.bottom),
            foot: beside ? radius : math.min(radius, 5.0),
            tailOffset: seamed ? seamTailOffset : BubbleTail.topOffset,
          ),
        ),
        child: ColoredBox(
          color: bubbleColor,
          child: fixedWidth != null
              ? SizedBox(width: math.max(fixedWidth, 150), child: growing)
              : ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth, minWidth: 64),
                  child: IntrinsicWidth(child: growing),
                ),
        ),
      );
      // What the bubble's parts draw in the theme colour turns to the bubble's text colour.
      if (outgoing) bubble = Theme(data: _outgoingTheme[theme] ??= bubbles.outgoingTheme(theme), child: bubble);
      if (tailed) {
        // Bubbles without a tail keep its room, so a run of them lines up.
        final side = tail ?? const SizedBox(width: BubbleTail.width);
        bubble = Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: beside ? CrossAxisAlignment.start : CrossAxisAlignment.end,
          children: [
            if (!outgoing) side,
            Flexible(child: bubble),
            if (outgoing) side,
          ],
        );
      }
    }

    final markup = message.o('reply_markup');
    if (markup?.type == 'replyMarkupInlineKeyboard') {
      bubble = ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: IntrinsicWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              bubble,
              _InlineKeyboard(session: session, message: message, markup: markup!, onTap: onTextTap),
            ],
          ),
        ),
      );
    }

    // With the avatar beside the bubble, what goes over the bubble goes over the
    // whole row, so the avatar and the tail line up with the bubble itself.
    final over = beside && (nameLabel != null || (quote != null && quoteAt == 1))
        ? overBubble(outgoing: outgoing, name: nameLabel, quote: quoteAt == 1 ? quote : null, tailed: !bare)
        : null;
    bubble = arrangeBubble(
      bubble: bubble,
      outgoing: outgoing,
      name: over == null ? nameLabel : null,
      quote: over != null && quoteAt == 1 ? null : quote,
      quoteAt: quoteAt,
      metaPlace: metaPlace,
      tailed: !bare,
      meta: !metaOutside
          ? null
          : OutsideLabel(
              backdrop: settings.metaBackdrop,
              child: _Footer(session: session, controller: controller, message: message, color: scheme.onSurfaceVariant, outgoing: outgoing, outside: true),
            ),
    );

    return AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      color: flash ? scheme.primary.withValues(alpha: 0.18) : Colors.transparent,
      padding: EdgeInsets.fromLTRB(8, messageGap(beside ? 6 : (showSender ? 5 : 1.5)), 8, messageGap(beside ? 6 : 1.5)),
      child: seamed
          ? seamRow(
              outgoing: outgoing,
              avatar: _avatar(avatarSize),
              over: nameLabel ?? quote!,
              gap: nameLabel != null ? 3 : 4,
              tailed: !bare,
              body: Column(
                crossAxisAlignment: outgoing ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (nameLabel != null && quote != null && quoteAt == 1)
                    Padding(
                      padding: EdgeInsets.only(left: outgoing ? 0 : tailRoomFor(!bare), right: outgoing ? tailRoomFor(!bare) : 0, bottom: 4),
                      child: quote,
                    ),
                  PressLift(outgoing: outgoing, onLift: onLongPress, child: bubble),
                ],
              ),
            )
          : withOver(
              outgoing: outgoing,
              over: over,
              indent: avatarSize + 6,
              row: Row(
                mainAxisAlignment: outgoing ? MainAxisAlignment.end : MainAxisAlignment.start,
                // WeChat lines the avatar up with the top of the bubble; groups otherwise
                // put it at the bottom of the sender's last message.
                crossAxisAlignment: beside ? CrossAxisAlignment.start : CrossAxisAlignment.end,
                children: [
                  if (!outgoing && (incomingGroup || beside))
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: beside || showAvatar ? _avatar(avatarSize) : SizedBox(width: avatarSize),
                    ),
                  Flexible(
                    child: PressLift(outgoing: outgoing, onLift: onLongPress, child: bubble),
                  ),
                  if (outgoing && beside) Padding(padding: const EdgeInsets.only(left: 6), child: _avatar(avatarSize)),
                ],
              ),
            ),
    );
  }

  Widget _avatar(double size) {
    final sender = message.o('sender_id');
    return GestureDetector(
      onTap: sender == null ? null : () => onSenderTap(sender),
      child: SenderAvatar(session: session, sender: sender, size: size),
    );
  }

  String _originName(Json? origin) {
    switch (origin?.type) {
      case 'messageOriginUser':
        return userDisplayName(session.users.users[origin!.i('sender_user_id')]);
      case 'messageOriginHiddenUser':
        return origin!.s('sender_name');
      case 'messageOriginChat':
        return session.chats[origin!.i('sender_chat_id')]?.s('title') ?? tr('群组');
      case 'messageOriginChannel':
        return session.chats[origin!.i('chat_id')]?.s('title') ?? tr('频道');
    }
    return tr('未知来源');
  }

  /// Content that lives inside a padded bubble and is neither plain text nor top media.
  Widget? _special(BuildContext context, Json content, String type, Color fg, double maxWidth) {
    switch (type) {
      case 'messageText':
        return null;
      case 'messageDocument':
        final d = content.o('document');
        return DocumentContent(session: session, file: d?.o('document'), title: d?.s('file_name') ?? tr('文件'), fg: fg, message: message);
      case 'messageAudio':
        final a = content.o('audio');
        final title = a == null ? tr('音频') : (a.s('title').isEmpty ? a.s('file_name') : a.s('title'));
        return DocumentContent(
          session: session,
          file: a?.o('audio'),
          title: title.isEmpty ? tr('音频') : title,
          subtitle: [if (a != null && a.s('performer').isNotEmpty) a.s('performer'), if (a != null) formatDuration(a.i('duration'))].join(' · '),
          icon: Icons.music_note,
          fg: fg,
          audioKey: 'audio:${message.i('chat_id')}:${message.i('id')}',
          message: message,
        );
      case 'messageVoiceNote':
        return VoiceContent(
          session: session,
          message: message,
          fg: fg,
          maxWidth: maxWidth,
          transcript: controller.transcripts[message.i('id')],
          transcribing: controller.transcribing.contains(message.i('id')),
          onTranscribe: () async {
            try {
              await controller.transcribe(message, App.settings.speechLocale);
            } catch (e) {
              if (context.mounted) showSnack(context, e is TdError ? describeError(e) : (e is StateError ? e.message : '$e'));
            }
          },
        );
      case 'messagePoll':
        return PollContent(session: session, message: message, fg: fg, maxWidth: maxWidth);
      case 'messageLocation':
      case 'messageLiveLocation':
      case 'messageVenue':
        return LocationContent(session: session, message: message, fg: fg, maxWidth: maxWidth);
      case 'messageContact':
        final c = content.o('contact');
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Avatar(session: session, id: c?.i('user_id') ?? 0, title: '${c?.s('first_name')} ${c?.s('last_name')}', size: 44),
            const SizedBox(width: 10),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${c?.s('first_name')} ${c?.s('last_name')}'.trim(),
                    style: TextStyle(color: fg, fontWeight: FontWeight.w600),
                  ),
                  Text('+${c?.s('phone_number')}', style: TextStyle(color: fg.withValues(alpha: 0.65), fontSize: 13)),
                ],
              ),
            ),
          ],
        );
      case 'messageCall':
        final missed = const {'callDiscardReasonMissed', 'callDiscardReasonDeclined'}.contains(content.o('discard_reason')?.type);
        final peer = controller.chat == null ? 0 : privateUserId(controller.chat!);
        final row = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(content.b('is_video') ? Icons.videocam : Icons.call, color: missed ? Theme.of(context).colorScheme.error : fg, size: 20),
            const SizedBox(width: 8),
            Text(
              '${content.b('is_video') ? tr('视频通话') : tr('语音通话')} · ${missed ? tr('未接通') : formatDuration(content.i('duration'))}',
              style: TextStyle(color: fg),
            ),
          ],
        );
        if (!CallService.instance.available || peer == 0 || peer == session.users.myId) return row;
        // Tapping a call in the history calls that person back.
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () async {
            final error = await CallService.instance.start(session, peer, video: content.b('is_video') && CallService.instance.videoAvailable);
            if (error != null && context.mounted) showSnack(context, error);
          },
          child: row,
        );
      case 'messageChecklist':
        return ChecklistContent(session: session, message: message, fg: fg, maxWidth: maxWidth);
      case 'messageGame':
        return GameContent(session: session, game: content.o('game') ?? const {}, fg: fg, maxWidth: maxWidth);
      case 'messageInvoice':
        return InvoiceContent(session: session, content: content, fg: fg, maxWidth: maxWidth, chatId: message.i('chat_id'));
      case 'messageStory':
        return StoryContent(session: session, content: content, fg: fg);
      case 'messagePaidMedia':
        return PaidMediaContent(session: session, content: content, fg: fg, maxWidth: maxWidth);
      case 'messageGiveaway':
      case 'messageGiveawayWinners':
        return GiveawayContent(session: session, content: content, fg: fg, maxWidth: maxWidth);
      case 'messageGift':
      case 'messageUpgradedGift':
        return GiftContent(session: session, content: content, fg: fg);
      case 'messageRichMessage':
        // Its text is the message's text, shown as usual; nothing more to draw.
        return null;
      default:
        final tag = contentTag(content);
        return Text(
          tag.isEmpty ? tr('[此版本暂不支持的消息]') : tag,
          style: TextStyle(color: fg.withValues(alpha: 0.7), fontStyle: FontStyle.italic),
        );
    }
  }

  /// Stickers, big emoji and round videos: no bubble background.
  Widget _bare(BuildContext context, Json content, String type, Color fg, double maxWidth, _Footer footer, List<Widget> header) {
    final Widget body;
    switch (type) {
      case 'messageSticker':
        final sticker = content.o('sticker') ?? const <String, dynamic>{};
        body = GestureDetector(
          // Tapping a sticker shows the set it comes from, where it can be added.
          onTap: sticker.i('set_id') == 0
              ? null
              : () async {
                  final picked = await showStickerSet(context, session, setId: sticker['set_id'], pick: true);
                  if (picked == null) return;
                  try {
                    await controller.sendSticker(picked);
                  } catch (e) {
                    if (context.mounted) showSnack(context, describeError(e));
                  }
                },
          child: StickerContent(session: session, sticker: sticker),
        );
      case 'messageText':
        final emoji = customEmojiOnly(content.o('text')) ?? const [];
        final size = switch (emoji.length) {
          1 => 96.0,
          2 => 72.0,
          _ => 60.0,
        };
        body = Row(
          mainAxisSize: MainAxisSize.min,
          children: [for (final (id, text) in emoji) CustomEmoji(session: session, id: id, size: size, fallback: text, color: fg)],
        );
      case 'messageAnimatedEmoji':
        final sticker = content.o('animated_emoji')?.o('sticker');
        body = sticker != null ? StickerContent(session: session, sticker: sticker, size: 96) : Text(content.s('emoji'), style: const TextStyle(fontSize: 56));
      // Plays in its circle, as in the official apps; one that destroys itself once seen opens on its own.
      case 'messageVideoNote' when message.o('self_destruct_type') == null && !content.b('is_secret'):
        body = SensitiveCover(
          session: session,
          message: message,
          small: true,
          child: VideoNoteContent(session: session, message: message, maxWidth: maxWidth),
        );
      case 'messageVideoNote':
        body = ClipOval(
          child: SensitiveCover(
            session: session,
            message: message,
            small: true,
            child: VideoContent(session: session, media: content.o('video_note') ?? const {}, fileKey: 'video', maxWidth: maxWidth, round: true),
          ),
        );
      case 'messageDice':
        body = DiceContent(session: session, message: message);
      default:
        body = Text(content.s('emoji'), style: const TextStyle(fontSize: 56));
    }
    final scheme = Theme.of(context).colorScheme;
    final reactions = message.o('interaction_info')?.o('reactions')?.l('reactions') ?? const <Json>[];
    return Column(
      crossAxisAlignment: message.b('is_outgoing') ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (header.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(bottom: 4),
            padding: const EdgeInsets.only(bottom: 6),
            decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(Radii.small)),
            child: IntrinsicWidth(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: header),
            ),
          ),
        body,
        const SizedBox(height: 3),
        if (reactions.isNotEmpty) _Reactions(controller: controller, message: message, outgoing: false),
        _MediaPill(
          child: _Footer(session: session, controller: controller, message: message, color: Colors.white, outgoing: footer.outgoing),
        ),
      ],
    );
  }
}

class _MediaPill extends StatelessWidget {
  const _MediaPill({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(Radii.small)),
    child: child,
  );
}

/// Time, edited mark, view count and delivery ticks.
class _Footer extends StatelessWidget {
  const _Footer({required this.session, required this.controller, required this.message, required this.color, required this.outgoing, this.outside = false});

  /// On the chat background rather than in the bubble: 未读 then stands out in the theme colour.
  final bool outside;

  final Session session;
  final ChatController controller;
  final Json message;
  final Color color;
  final bool outgoing;

  bool get _edited => message.i('edit_date') > 0;

  int get _views => message.o('interaction_info')?.i('view_count') ?? 0;

  /// Seconds after which the message disappears once it has been read; 0 if it stays.
  int get _selfDestruct {
    final type = message.o('self_destruct_type');
    return type?.type == 'messageSelfDestructTypeTimer' ? type!.i('self_destruct_time') : 0;
  }

  /// Sent with an effect, and effects are not put out of sight (CCGram 净化):
  /// then it is neither marked nor played.
  bool get _effect => message.i('effect_id') != 0 && App.settings.shows(Tidied.effects);

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: color, fontSize: 11, height: 1.2);
    Widget? tick;
    // What the tick says, so a change (sent, read, read by more) pops in.
    Object? tickState;
    if (outgoing) {
      final sending = message.o('sending_state');
      if (sending?.type == 'messageSendingStateFailed') {
        tick = Icon(Icons.error_outline, size: 14, color: Theme.of(context).colorScheme.error);
        tickState = 'failed';
      } else if (sending != null) {
        tick = Icon(Icons.schedule, size: 13, color: color);
        tickState = 'sending';
      } else {
        final read = message.i('id') <= (controller.chat?.i('last_read_outbox_message_id') ?? 0);
        final counted = read && App.settings.groupReadCount;
        final readers = counted ? controller.readersOf(message) : null;
        tickState = (read, readers);
        tick = ReadMark(
          read: read,
          color: color,
          unreadColor: outside ? Theme.of(context).colorScheme.primary : null,
          readers: readers,
          others: counted ? controller.readersPossible : 0,
          allColor: outside ? Theme.of(context).colorScheme.primary : BubbleColors.of(context).outgoingLink,
        );
      }
    }
    return MediaQuery.withNoTextScaling(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (message.b('is_pinned'))
            Padding(
              padding: const EdgeInsets.only(right: 3),
              child: Icon(Icons.push_pin, size: 11, color: color),
            ),
          if (_views > 0) ...[
            Icon(Icons.visibility_outlined, size: 13, color: color),
            const SizedBox(width: 2),
            Text(formatCount(_views), style: style),
            const SizedBox(width: 5),
          ],
          if (_selfDestruct > 0) ...[Icon(Icons.timer_outlined, size: 12, color: color), Text('${ttlText(_selfDestruct).replaceAll(' ', '')} ', style: style)],
          ...Addons.instance.messageMarks(context, message, style),
          if (_edited) Text(tr('已编辑 '), style: style),
          if (_effect)
            EffectBadge(
              key: ValueKey('effect-${message.i('chat_id')}-${message.i('id')}'),
              session: session,
              message: message,
              color: color,
              outgoing: outgoing,
              lastReadInbox: controller.chat?.i('last_read_inbox_message_id') ?? 0,
            ),
          Text(formatTime(message.i('date')), style: style),
          if (tick != null) ...[
            const SizedBox(width: 3),
            FadeSwap(
              scale: true,
              child: KeyedSubtree(key: ValueKey(tickState), child: tick),
            ),
          ],
        ],
      ),
    );
  }
}

class _ReplyPreview extends StatelessWidget {
  const _ReplyPreview({
    required this.session,
    required this.controller,
    required this.reply,
    required this.fg,
    required this.onTap,
    this.accent,
    this.outside = false,
  });

  /// Inside the bubble: the colour of the quote's bar and name.
  final Color? accent;

  /// On its own beside the bubble, as WeChat shows it: grey, "name: text".
  final bool outside;

  final Session session;
  final ChatController controller;
  final Json reply;
  final Color fg;
  final void Function(int messageId) onTap;

  /// A small picture of the quoted photo or video. None for what is not to be
  /// seen at a glance: a picture that destroys itself, is covered, or is held back.
  Widget? _thumbOf(Json target) {
    final content = target.o('content');
    if (content == null || target.o('self_destruct_type') != null || content.b('is_secret') || content.b('has_spoiler')) return null;
    if (messageRestriction(session, target) != null || isSensitive(session, target)) return null;
    switch (content.type) {
      case 'messagePhoto':
        final photo = content.o('photo');
        final small = pickPhotoSize(photo, target: 100)?.o('photo');
        if (small == null && photo?.o('minithumbnail') == null) return null;
        return TdImage(session: session, file: small, minithumbnail: photo?.o('minithumbnail'), cacheWidth: 120);
      case 'messageVideo' || 'messageAnimation':
        final media = content.o(content.type == 'messageVideo' ? 'video' : 'animation');
        final thumb = media?.o('thumbnail');
        final still = const {'thumbnailFormatJpeg', 'thumbnailFormatPng', 'thumbnailFormatWebp'}.contains(thumb?.o('format')?.type);
        if (!still && media?.o('minithumbnail') == null) return null;
        return TdImage(session: session, file: still ? thumb?.o('file') : null, minithumbnail: media?.o('minithumbnail'), cacheWidth: 120);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chatId = reply.i('chat_id');
    final messageId = reply.i('message_id');
    final sameChat = chatId == 0 || chatId == controller.chatId;
    final quote = reply.o('quote')?.o('text')?.s('text') ?? '';

    Widget build(Json? target) {
      String name;
      String text;
      if (target != null) {
        name = senderName(session, target.o('sender_id'));
        text = quote.isNotEmpty ? quote : messagePreview(session, target);
      } else {
        final origin = reply.o('origin');
        name = switch (origin?.type) {
          'messageOriginUser' => userDisplayName(session.users.users[origin!.i('sender_user_id')]),
          'messageOriginHiddenUser' => origin!.s('sender_name'),
          'messageOriginChat' => session.chats[origin!.i('sender_chat_id')]?.s('title') ?? '',
          'messageOriginChannel' => session.chats[origin!.i('chat_id')]?.s('title') ?? '',
          _ => '',
        };
        final c = reply.o('content');
        text = quote.isNotEmpty ? quote : (c == null ? tr('消息') : (contentText(c).isEmpty ? contentTag(c) : contentText(c)));
      }
      final tap = sameChat && messageId != 0 ? () => onTap(messageId) : null;
      if (outside) return OutsideQuote(name: name, text: text, onTap: tap);
      return InsideQuote(name: name, text: text, accent: accent ?? scheme.primary, fg: fg, thumb: target == null ? null : _thumbOf(target), onTap: tap);
    }

    // The name shown follows the person or chat it belongs to as it changes.
    Widget named(Json? target) => ListenableBuilder(
      listenable: target != null ? senderListenable(session, target.o('sender_id')) : originListenable(session, reply.o('origin')),
      builder: (context, _) => build(target),
    );

    if (!sameChat || messageId == 0) return named(null);
    final loaded = controller.byId(messageId);
    if (loaded != null) return named(loaded);
    return FutureBuilder<Json?>(future: controller.fetchReplied(messageId), builder: (context, snap) => named(snap.data));
  }
}

/// What to listen to so a name shown for [sender] stays current: the user, or
/// the chat for messages sent on behalf of one.
Listenable senderListenable(Session session, Json? sender) =>
    sender?.type == 'messageSenderChat' ? session.chats.chatListenable(sender!.i('chat_id')) : session.users.userListenable(senderIdOf(sender));

/// What to listen to so the name of a forwarded or quoted message's origin stays current.
Listenable originListenable(Session session, Json? origin) => switch (origin?.type) {
  'messageOriginUser' => session.users.userListenable(origin!.i('sender_user_id')),
  'messageOriginChat' => session.chats.chatListenable(origin!.i('sender_chat_id')),
  'messageOriginChannel' => session.chats.chatListenable(origin!.i('chat_id')),
  _ => const _Unchanging(),
};

/// A name that never changes (a hidden user's), so nothing to listen to.
class _Unchanging implements Listenable {
  const _Unchanging();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}

class _Reactions extends StatelessWidget {
  const _Reactions({required this.controller, required this.message, required this.outgoing});

  final ChatController controller;
  final Json message;
  final bool outgoing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reactions = message.o('interaction_info')?.o('reactions')?.l('reactions') ?? const <Json>[];
    // One just added pops in; those already there when the message was drawn stay put.
    final fresh = controller.freshReactions(message, [for (final r in reactions) reactionKey(r.o('type'))]);
    return Wrap(
      spacing: 5,
      runSpacing: 4,
      children: [
        for (final r in reactions)
          PopIn(
            key: ValueKey(reactionKey(r.o('type'))),
            play: fresh.contains(reactionKey(r.o('type'))),
            child: GestureDetector(
              onTap: switch (r.o('type')?.type) {
                'reactionTypeEmoji' || 'reactionTypeCustomEmoji' => () async {
                  // Adding a custom emoji needs Premium; taking one's own back does not.
                  final premium = controller.session.users.myUser?.b('is_premium') ?? false;
                  if (r.o('type')!.type == 'reactionTypeCustomEmoji' && !r.b('is_chosen') && !premium) {
                    showSnack(context, tr('用自定义表情回应需要 Telegram Premium'));
                    return;
                  }
                  try {
                    await controller.toggleReactionType(message, r.o('type')!);
                  } catch (e) {
                    if (context.mounted) showSnack(context, describeError(e));
                  }
                },
                // More Stars for it, unless Stars are put out of sight.
                'reactionTypePaid' when App.settings.shows(Tidied.gifts) => () => showPaidReactionSheet(context, controller.session, message),
                _ => null,
              },
              child: AnimatedContainer(
                duration: Motion.short,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: r.b('is_chosen') ? scheme.primary : scheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    switch (r.o('type')) {
                      final t? when t.type == 'reactionTypeCustomEmoji' => CustomEmoji(
                        session: controller.session,
                        id: t.i('custom_emoji_id'),
                        size: 18,
                        color: r.b('is_chosen') ? scheme.onPrimary : scheme.primary,
                      ),
                      final t => Text(switch (t?.type) {
                        'reactionTypeEmoji' => t!.s('emoji'),
                        'reactionTypePaid' => '⭐',
                        _ => '✨',
                      }, style: const TextStyle(fontSize: 15)),
                    },
                    const SizedBox(width: 4),
                    RollingCount(
                      count: r.i('total_count'),
                      text: formatCount(r.i('total_count')),
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: r.b('is_chosen') ? scheme.onPrimary : scheme.primary),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _InlineKeyboard extends StatelessWidget {
  const _InlineKeyboard({required this.session, required this.message, required this.markup, required this.onTap});

  final Session session;
  final Json message;
  final Json markup;
  final void Function(TextTap tap) onTap;

  void onUrl(String url) => onTap(UrlTap(url));

  /// The bot the buttons are from.
  int get _bot => message.i('via_bot_user_id') != 0 ? message.i('via_bot_user_id') : senderIdOf(message.o('sender_id'));

  /// Asks the bot what pressing a button does, and does it: open a link, or show
  /// the bot's note (as an alert when the bot wants one).
  Future<void> _callback(BuildContext context, Json payload) async {
    try {
      final r = await session.send('getCallbackQueryAnswer', {'chat_id': message.i('chat_id'), 'message_id': message.i('id'), 'payload': payload});
      if (!context.mounted) return;
      if (r.s('url').isNotEmpty) {
        onUrl(r.s('url'));
      } else if (r.s('text').isNotEmpty && r.b('show_alert')) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            content: Text(r.s('text')),
            actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('好')))],
          ),
        );
      } else if (r.s('text').isNotEmpty) {
        showSnack(context, r.s('text'));
      }
    } catch (e) {
      if (context.mounted) showSnack(context, describeError(e));
    }
  }

  Future<void> _press(BuildContext context, Json button) async {
    final type = button.o('type');
    switch (type?.type) {
      case 'inlineKeyboardButtonTypeUrl':
        onUrl(type!.s('url'));
      case 'inlineKeyboardButtonTypeWebApp':
        await openMiniApp(
          context,
          session,
          botId: _bot,
          source: MiniAppSource.inlineButton,
          chatId: message.i('chat_id'),
          url: type!.s('url'),
          onInlineQuery: (text) => onTap(InlineQueryTap(text)),
          onLink: (url) async => onUrl(url),
        );
      case 'inlineKeyboardButtonTypeCallback':
        await _callback(context, {'@type': 'callbackQueryPayloadData', 'data': type!.s('data')});
      case 'inlineKeyboardButtonTypeCallbackGame':
        // The game's page comes back as the answer's link.
        await _callback(context, {'@type': 'callbackQueryPayloadGame', 'game_short_name': message.o('content')?.o('game')?.s('short_name') ?? ''});
      case 'inlineKeyboardButtonTypeCallbackWithPassword':
        // Sensitive actions (such as handing a bot over) need the two-step password,
        // typed on the in-app keyboard like everywhere else.
        final password = await askSecret(context, title: tr('输入两步验证密码'), subtitle: tr('机器人的这个操作需要验证你的两步验证密码。'), submitLabel: tr('确认'));
        if (password == null || !context.mounted) return;
        await _callback(context, {'@type': 'callbackQueryPayloadDataWithPassword', 'password': password, 'data': type!.s('data')});
      case 'inlineKeyboardButtonTypeLoginUrl':
        await _loginUrl(context, type!);
      case 'inlineKeyboardButtonTypeUser':
        try {
          final chat = await session.send('createPrivateChat', {'user_id': type!.i('user_id'), 'force': false});
          if (context.mounted) openChat(context, session, chat.i('id'));
        } catch (e) {
          if (context.mounted) showSnack(context, describeError(e));
        }
      case 'inlineKeyboardButtonTypeCopyText':
        await Clipboard.setData(ClipboardData(text: type!.s('text')));
        if (context.mounted) showSnack(context, tr('已复制'));
      case 'inlineKeyboardButtonTypeBuy':
        await payInvoice(context, session, {'@type': 'inputInvoiceMessage', 'chat_id': message.i('chat_id'), 'message_id': message.i('id')});
      case 'inlineKeyboardButtonTypeSwitchInline':
        // "@bot query" in a message box: this chat's, or one the user picks.
        final name = usernameOf(session.users.users[_bot]);
        if (name == null) return;
        final text = '@$name ${type!.s('query')}';
        final target = type.o('target_chat');
        if (target?.type != 'targetChatChosen') {
          onTap(InlineQueryTap(text));
          return;
        }
        await switchInlineToChosenChat(context, session, text, target!.o('types'));
      case 'inlineKeyboardButtonTypeDisabled':
        break;
      default:
        showSnack(context, tr('这个按钮请在官方 Telegram 应用里使用'));
    }
  }

  /// "Log in with Telegram" buttons: the site may need the user's consent first.
  Future<void> _loginUrl(BuildContext context, Json type) async {
    final ids = {'chat_id': message.i('chat_id'), 'message_id': message.i('id'), 'button_id': type.i('id')};
    try {
      final info = await session.send('getLoginUrlInfo', ids);
      if (!context.mounted) return;
      if (info.type == 'loginUrlInfoOpen') {
        onUrl(info.s('url'));
        return;
      }
      var allowMessages = info.b('request_write_access');
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setDialog) => AlertDialog(
            title: Text(tr('登录 {domain}？', {'domain': info.s('domain')})),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('这个网站会获得你的 Telegram 名字、用户名和头像。')),
                if (info.b('request_write_access'))
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: allowMessages,
                    title: Text(tr('允许机器人给我发消息')),
                    onChanged: (v) => setDialog(() => allowMessages = v ?? false),
                  ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('只打开链接'))),
              TextButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('登录'))),
            ],
          ),
        ),
      );
      if (ok == null || !context.mounted) return;
      if (!ok) {
        onUrl(info.s('url'));
        return;
      }
      final url = await session.send('getLoginUrl', {...ids, 'allow_write_access': allowMessages});
      if (context.mounted) onUrl(url.s('url'));
    } catch (e) {
      if (context.mounted) showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rows = markup['rows'];
    if (rows is! List) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final row in rows)
          if (row is List)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Row(
                children: [
                  for (var i = 0; i < row.length; i++)
                    if (row[i] is Map<String, dynamic>)
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(left: i == 0 ? 0 : 3),
                          child: Material(
                            color: scheme.onSurface.withValues(alpha: 0.3),
                            borderRadius: BorderRadius.circular(Radii.small),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(Radii.small),
                              onTap: () => _press(context, row[i] as Json),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
                                child: Text(
                                  (row[i] as Json).s('text'),
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w500, fontSize: 14),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                ],
              ),
            ),
      ],
    );
  }
}

/// The little tail of a bubble (个性化 (CCGram 特性)), drawn beside it in its colour: a short
/// point towards the avatar near the top (as in WeChat), or a curl at the bottom
/// (as in iMessage).
class BubbleTail extends StatelessWidget {
  const BubbleTail({super.key, required this.color, required this.outgoing, required this.top, this.offset = topOffset});

  final Color color;

  /// On the right of the bubble, pointing right.
  final bool outgoing;
  final bool top;

  /// How far down the point near the top is.
  final double offset;

  static const width = 7.0;

  /// The point near the top: how far down it is, and how tall.
  static const topOffset = 12.0;
  static const topHeight = 12.0;

  /// The curl at the foot: how tall.
  static const bottomHeight = 16.0;

  @override
  Widget build(BuildContext context) {
    final paint = CustomPaint(size: Size(width, top ? topHeight : bottomHeight), painter: _TailPainter(color, outgoing, top));
    return top
        ? Padding(
            padding: const EdgeInsets.only(top: topOffset),
            child: paint,
          )
        : paint;
  }
}

class _TailPainter extends CustomPainter {
  _TailPainter(this.color, this.right, this.top);

  final Color color;
  final bool right;
  final bool top;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    // Drawn pointing left (beside a received bubble), mirrored for a sent one.
    if (right) {
      canvas.translate(w, 0);
      canvas.scale(-1, 1);
    }
    final path = Path();
    if (top) {
      path
        ..moveTo(w + 0.5, 0)
        ..lineTo(1.2, h / 2 - 1.2)
        ..quadraticBezierTo(0, h / 2, 1.2, h / 2 + 1.2)
        ..lineTo(w + 0.5, h)
        ..close();
    } else {
      // Its underside runs on from the bubble's foot, with no step between them.
      path
        ..moveTo(w + 0.5, 0)
        ..quadraticBezierTo(w, h * 0.8, 0, h)
        ..lineTo(w + 0.5, h)
        ..close();
    }
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_TailPainter old) => old.color != color || old.right != right || old.top != top;
}

/// Under a channel post: who commented lately and how many comments there are,
/// or an invitation to be the first. Opens them.
class _CommentsRow extends StatelessWidget {
  const _CommentsRow({required this.session, required this.post, required this.fg, required this.accent, required this.ring, required this.onTap});

  final Session session;
  final Json post;
  final Color fg;
  final Color accent;

  /// Around each face, in the bubble's colour, where they overlap.
  final Color ring;
  final VoidCallback onTap;

  static const _face = 22.0;
  static const _overlap = 14.0;

  @override
  Widget build(BuildContext context) {
    final replies = post.o('interaction_info')!.o('reply_info')!;
    final count = replies.i('reply_count');
    final faces = count == 0 ? const <Json>[] : replies.l('recent_replier_ids').take(3).toList();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: fg.withValues(alpha: 0.12), width: 0.5)),
        ),
        padding: const EdgeInsets.fromLTRB(10, 7, 6, 7),
        child: Row(
          children: [
            if (faces.isEmpty)
              Icon(Icons.chat_bubble_outline_rounded, size: 19, color: accent)
            else
              SizedBox(
                width: _face + _overlap * (faces.length - 1),
                height: _face,
                child: Stack(
                  children: [
                    for (final (i, sender) in faces.indexed)
                      Positioned(
                        left: _overlap * i,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: ring, width: 1),
                          ),
                          child: ClipOval(
                            child: SenderAvatar(session: session, sender: sender, size: _face),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                count == 0 ? tr('发表评论') : tr('{n} 条评论', {'n': count}),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: accent, fontSize: 14.5, fontWeight: FontWeight.w500),
              ),
            ),
            Icon(Icons.chevron_right, size: 20, color: accent),
          ],
        ),
      ),
    );
  }
}

/// What tells one reaction on a message from another.
String reactionKey(Json? type) => switch (type?.type) {
  'reactionTypeEmoji' => 'e:${type!.s('emoji')}',
  'reactionTypeCustomEmoji' => 'c:${type!.i('custom_emoji_id')}',
  'reactionTypePaid' => 'paid',
  _ => '?',
};
