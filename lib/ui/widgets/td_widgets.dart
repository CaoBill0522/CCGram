import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../td/td_json.dart';
import 'motion.dart';
import '../../l10n/l10n.dart';

/// Rebuilds whenever the download state of a TDLib file changes and (optionally)
/// starts the download when first shown.
class TdFileBuilder extends StatefulWidget {
  const TdFileBuilder({super.key, required this.session, required this.file, required this.builder, this.autoDownload = true, this.priority = 8});

  final Session session;
  final Json? file;
  final bool autoDownload;
  final int priority;
  final Widget Function(BuildContext context, String? path, double progress, bool downloading) builder;

  @override
  State<TdFileBuilder> createState() => _TdFileBuilderState();
}

class _TdFileBuilderState extends State<TdFileBuilder> {
  @override
  void initState() {
    super.initState();
    _kick();
  }

  @override
  void didUpdateWidget(TdFileBuilder old) {
    super.didUpdateWidget(old);
    if (old.file?.i('id') != widget.file?.i('id') || (!old.autoDownload && widget.autoDownload)) _kick();
  }

  void _kick() {
    final f = widget.file;
    if (f != null && widget.autoDownload) widget.session.files.download(f, priority: widget.priority);
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.file;
    if (f == null) return widget.builder(context, null, 0, false);
    final files = widget.session.files;
    return ListenableBuilder(
      listenable: files.listenable(f.i('id')),
      builder: (context, _) => widget.builder(context, files.pathOf(f), files.progress(f), files.isDownloading(f)),
    );
  }
}

/// TDLib's tiny inline JPEG preview, blurred, used while the real image downloads.
class MiniThumb extends StatelessWidget {
  const MiniThumb({super.key, required this.minithumbnail, this.fit = BoxFit.cover});

  final Json? minithumbnail;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final data = minithumbnail?.s('data') ?? '';
    if (data.isEmpty) return ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest);
    return ClipRect(
      child: ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: 8, sigmaY: 8, tileMode: TileMode.clamp),
        child: Image.memory(base64Decode(data), fit: fit, gaplessPlayback: true, width: double.infinity, height: double.infinity),
      ),
    );
  }
}

/// A TDLib image file with a blurred placeholder.
class TdImage extends StatelessWidget {
  const TdImage({
    super.key,
    required this.session,
    required this.file,
    this.minithumbnail,
    this.fit = BoxFit.cover,
    this.priority = 8,
    this.cacheWidth,
    this.autoDownload = true,
  });

  /// Without it, only what is downloaded already (or asked for elsewhere) shows.
  final bool autoDownload;

  final Session session;
  final Json? file;
  final Json? minithumbnail;
  final BoxFit fit;
  final int priority;
  final int? cacheWidth;

  @override
  Widget build(BuildContext context) {
    return TdFileBuilder(
      session: session,
      file: file,
      priority: priority,
      autoDownload: autoDownload,
      builder: (context, path, progress, downloading) {
        if (path == null) return MiniThumb(minithumbnail: minithumbnail, fit: fit);
        return Image.file(
          File(path),
          fit: fit,
          gaplessPlayback: true,
          cacheWidth: cacheWidth,
          width: double.infinity,
          height: double.infinity,
          errorBuilder: (_, _, _) => MiniThumb(minithumbnail: minithumbnail, fit: fit),
        );
      },
    );
  }
}

/// The shape of avatars, set in 个性化 (CCGram 特性): rounded squares, as in
/// WeChat, or circles. Part of the theme, so changing it morphs every avatar on
/// screen from one shape to the other.
class AvatarStyle extends ThemeExtension<AvatarStyle> {
  const AvatarStyle({this.corner = square});

  /// The corner radius as a share of the avatar's width.
  final double corner;

  static const square = 0.16;
  static const round = 0.5;

  static AvatarStyle of(BuildContext context) => Theme.of(context).extension<AvatarStyle>() ?? const AvatarStyle();

  /// The corners of an avatar [size] wide; also for what is laid over one.
  BorderRadius radius(double size) => BorderRadius.circular(size * corner);

  @override
  AvatarStyle copyWith({double? corner}) => AvatarStyle(corner: corner ?? this.corner);

  @override
  AvatarStyle lerp(AvatarStyle? other, double t) => other == null ? this : AvatarStyle(corner: ui.lerpDouble(corner, other.corner, t)!);
}

/// Avatar: the photo if there is one, otherwise coloured initials, in the shape
/// [AvatarStyle] gives.
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.session, required this.id, required this.title, this.photo, this.size = 48, this.icon});

  final Session session;
  final int id;
  final String title;

  /// `chatPhotoInfo` or `profilePhoto` (both have a `small` file).
  final Json? photo;
  final double size;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final color = avatarColor(id);
    final fallback = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color.lerp(color, Colors.white, 0.18)!, color]),
      ),
      child: Center(
        child: icon != null
            ? Icon(icon, color: Colors.white, size: size * 0.5)
            : Text(
                initialsOf(title),
                textScaler: TextScaler.noScaling,
                // Never underlined, even where no page's text style reaches.
                style: TextStyle(color: Colors.white, fontSize: size * 0.38, fontWeight: FontWeight.w600, decoration: TextDecoration.none),
              ),
      ),
    );
    final small = icon == null ? photo?.o('small') : null;
    final image = small == null
        ? fallback
        : TdFileBuilder(
            session: session,
            file: small,
            priority: 4,
            builder: (context, path, _, _) => path == null
                ? fallback
                : Image.file(File(path), fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: (size * 3).round(), errorBuilder: (_, _, _) => fallback),
          );
    return SizedBox(
      width: size,
      height: size,
      child: ClipRRect(borderRadius: AvatarStyle.of(context).radius(size), child: image),
    );
  }
}

/// An icon in an avatar's shape, standing where an avatar would: shortcuts such
/// as "add contact", the archive, someone not loaded yet.
class IconAvatar extends StatelessWidget {
  const IconAvatar({super.key, required this.icon, this.size = 40, this.color, this.foreground});

  final IconData icon;
  final double size;

  /// The square's colour; a soft grey if not given.
  final Color? color;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color ?? scheme.surfaceContainerHigh, borderRadius: AvatarStyle.of(context).radius(size)),
      child: Icon(icon, size: size * 0.52, color: foreground ?? (color == null ? scheme.onSurfaceVariant : Colors.white)),
    );
  }
}

class ChatAvatar extends StatelessWidget {
  const ChatAvatar({super.key, required this.session, required this.chatId, this.size = 48});

  final Session session;
  final int chatId;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session.chats.chatListenable(chatId),
      builder: (context, _) {
        final chat = session.chats[chatId];
        if (chat == null) return Avatar(session: session, id: chatId, title: '?', size: size);
        if (isSavedMessages(session, chat)) {
          return Avatar(session: session, id: 5, title: '', size: size, icon: Icons.bookmark_rounded);
        }
        return Avatar(session: session, id: chatId, title: chat.s('title'), photo: chat.o('photo'), size: size);
      },
    );
  }
}

/// A chat's avatar that flies over to the same chat's avatar on the page opened
/// next (the chat's title bar and its info page), growing or shrinking on the way.
class ChatAvatarHero extends StatelessWidget {
  const ChatAvatarHero({super.key, required this.session, required this.chatId, required this.size});

  final Session session;
  final int chatId;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Hero(
      tag: ('chat-avatar', chatId),
      // Drawn large and scaled, so the initials keep their proportions in flight.
      flightShuttleBuilder: (_, _, _, _, _) => heroShuttle(
        FittedBox(
          child: ChatAvatar(session: session, chatId: chatId, size: 96),
        ),
      ),
      child: ChatAvatar(session: session, chatId: chatId, size: size),
    );
  }
}

class UserAvatar extends StatelessWidget {
  const UserAvatar({super.key, required this.session, required this.userId, this.size = 40});

  final Session session;
  final int userId;
  final double size;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session.users.userListenable(userId),
      builder: (context, _) {
        final user = session.users.users[userId];
        return Avatar(session: session, id: userId, title: userDisplayName(user), photo: user?.o('profile_photo'), size: size);
      },
    );
  }
}

/// Avatar for a message sender, which is either a user or a chat (channel / anonymous admin).
class SenderAvatar extends StatelessWidget {
  const SenderAvatar({super.key, required this.session, required this.sender, this.size = 36});

  final Session session;
  final Json? sender;
  final double size;

  @override
  Widget build(BuildContext context) {
    final id = senderIdOf(sender);
    return sender?.type == 'messageSenderUser' ? UserAvatar(session: session, userId: id, size: size) : ChatAvatar(session: session, chatId: id, size: size);
  }
}

class CenteredMessage extends StatelessWidget {
  const CenteredMessage({super.key, required this.icon, required this.title, this.subtitle, this.action});

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      // Eases in, so an empty page reads as a state rather than a glitch.
      child: Appear(since: DateTime.now(), scale: 0.94, child: _content(context, scheme)),
    );
  }

  Widget _content(BuildContext context, ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 56, color: scheme.outline),
          const SizedBox(height: 16),
          Text(title, style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
          if (subtitle != null) ...[
            const SizedBox(height: 8),
            Text(
              subtitle!,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              textAlign: TextAlign.center,
            ),
          ],
          if (action != null) ...[const SizedBox(height: 20), action!],
        ],
      ),
    );
  }
}

/// The rounded pill that shows a count (unread messages, mentions): as wide as
/// its text, at least round. [ring] draws an outline, to set it apart from what
/// it sits on.
class CountBadge extends StatelessWidget {
  const CountBadge({super.key, required this.color, required this.foreground, required this.child, this.ring});

  final Color color;
  final Color foreground;
  final Color? ring;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 20, minHeight: 20),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(10),
        border: ring == null ? null : Border.all(color: ring!, width: 1.5),
      ),
      alignment: Alignment.center,
      child: DefaultTextStyle(
        style: TextStyle(color: foreground, fontSize: 12, fontWeight: FontWeight.w600, height: 1.1),
        child: MediaQuery.withNoTextScaling(child: child),
      ),
    );
  }
}

/// True while an input method (pinyin, kana, …) is still spelling a word in the field.
bool isComposing(TextEditingValue value) => value.composing.isValid && !value.composing.isCollapsed;

/// A thin progress line under an app bar that holds a search field.
///
/// It keeps its place when idle: an app bar that gains or loses its `bottom`
/// rebuilds its title, and a text field rebuilt that way drops the word an
/// input method is spelling.
class SearchProgress extends StatelessWidget implements PreferredSizeWidget {
  const SearchProgress(this.active, {super.key});

  final bool active;

  @override
  Size get preferredSize => const Size.fromHeight(2);

  @override
  Widget build(BuildContext context) => active ? const LinearProgressIndicator(minHeight: 2) : const SizedBox(height: 2);
}

void showSnack(BuildContext context, String text) {
  final m = ScaffoldMessenger.maybeOf(context);
  m?.hideCurrentSnackBar();
  m?.showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating, duration: snackDuration(text)));
}

/// Long enough to read [text]: "已复制" goes quickly, a reason with advice stays a while.
Duration snackDuration(String text) => Duration(milliseconds: (2500 + text.length * 70).clamp(2500, 9000));

Future<bool> confirm(BuildContext context, String title, {String? message, String? ok, bool destructive = false}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: message == null ? null : Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('取消'))),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          style: destructive ? TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error) : null,
          child: Text(ok ?? tr('确定')),
        ),
      ],
    ),
  );
  return r ?? false;
}
