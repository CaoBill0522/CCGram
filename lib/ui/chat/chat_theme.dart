// A private chat's Telegram theme (聊天主题) drawn: sent bubbles in its colour
// and its background behind the messages; and picking one.
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/chat_themes.dart';
import '../../core/session.dart';
import '../../core/settings.dart';
import '../../l10n/l10n.dart';
import '../../td/td_json.dart';
import '../widgets/td_widgets.dart';
import '../widgets/design.dart';

/// The background colours of the chat's theme, for the wallpaper behind the messages.
class ChatThemeBackground extends InheritedWidget {
  const ChatThemeBackground({super.key, required this.colors, required super.child});

  final List<Color> colors;

  static List<Color>? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ChatThemeBackground>()?.colors;

  @override
  bool updateShouldNotify(ChatThemeBackground old) => !_sameColors(old.colors, colors);
}

bool _sameColors(List<Color> a, List<Color> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Gives [child] (a chat's page) the colours of the chat's theme, if it has one.
class ChatThemeScope extends StatefulWidget {
  const ChatThemeScope({super.key, required this.session, required this.chatId, required this.child});

  final Session session;
  final int chatId;
  final Widget child;

  @override
  State<ChatThemeScope> createState() => _ChatThemeScopeState();
}

class _ChatThemeScopeState extends State<ChatThemeScope> {
  Json? _for;
  Brightness? _brightness;
  ThemeData? _theme;
  List<Color> _background = const [];

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    return ListenableBuilder(
      listenable: Listenable.merge([s.chats.chatListenable(widget.chatId), s.chatThemes, App.settings]),
      child: widget.child,
      builder: (context, child) {
        final base = Theme.of(context);
        // With chat themes put out of sight (CCGram 净化), every chat looks the
        // way the app is set to look.
        final settings = !App.settings.shows(Tidied.chatThemes)
            ? null
            : s.chatThemes.settingsFor(s.chats[widget.chatId]?.o('theme'), dark: base.brightness == Brightness.dark);
        if (settings == null) return child!;
        // Worked out again only when the theme or the brightness changes, so the
        // page below is not rebuilt for every update to the chat.
        if (!identical(settings, _for) || _brightness != base.brightness) {
          _for = settings;
          _brightness = base.brightness;
          final bubbles = BubbleColors.of(context);
          final out = themeOutgoingColor(settings);
          _background = themeBackgroundColors(settings);
          _theme = base.copyWith(
            extensions: [
              bubbles.copyWith(
                outgoing: out,
                onOutgoing: out == null ? null : (out.computeLuminance() > 0.45 ? const Color(0xFF111111) : Colors.white),
                background: _background.isEmpty ? null : _background.first,
              ),
            ],
          );
        }
        return Theme(
          data: _theme!,
          child: ChatThemeBackground(colors: _background, child: child!),
        );
      },
    );
  }
}

/// Picks the chat's theme, seen by both sides, or none.
Future<void> pickChatTheme(BuildContext context, Session s, int chatId) async {
  final themes = s.chatThemes.themes;
  if (themes.isEmpty) {
    showSnack(context, tr('暂时没有可用的聊天主题'));
    return;
  }
  final current = s.chats[chatId]?.o('theme');
  final currentName = current?.type == 'chatThemeEmoji' ? current!.s('name') : null;
  final dark = Theme.of(context).brightness == Brightness.dark;
  final picked = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      Widget chip(String? name, Widget preview) => GestureDetector(
        onTap: () => Navigator.pop(context, name ?? ''),
        child: Container(
          width: 72,
          margin: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Radii.large),
            border: Border.all(color: name == currentName ? scheme.primary : scheme.outlineVariant, width: name == currentName ? 2.5 : 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: preview,
        ),
      );
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(tr('聊天主题'), style: Theme.of(context).textTheme.titleMedium),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(tr('你们两个人都会看到这个主题。'), style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
            ),
            SizedBox(
              height: 104,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  chip(
                    null,
                    Center(
                      child: Text(tr('无'), style: TextStyle(color: scheme.onSurfaceVariant)),
                    ),
                  ),
                  for (final t in themes)
                    if (t.o(dark ? 'dark_settings' : 'light_settings') case final settings?)
                      chip(
                        t.s('name'),
                        DecoratedBox(
                          decoration: BoxDecoration(gradient: _gradient(themeBackgroundColors(settings), scheme.surfaceContainer)),
                          child: Stack(
                            children: [
                              Positioned(
                                right: 8,
                                top: 14,
                                child: Container(
                                  width: 38,
                                  height: 16,
                                  decoration: BoxDecoration(color: themeOutgoingColor(settings) ?? scheme.primary, borderRadius: BorderRadius.circular(8)),
                                ),
                              ),
                              Positioned(
                                left: 8,
                                top: 38,
                                child: Container(
                                  width: 32,
                                  height: 16,
                                  decoration: BoxDecoration(color: scheme.surface, borderRadius: BorderRadius.circular(8)),
                                ),
                              ),
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 6,
                                child: Text(t.s('name'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 22)),
                              ),
                            ],
                          ),
                        ),
                      ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      );
    },
  );
  if (picked == null || picked == (currentName ?? '')) return;
  try {
    await s.send('setChatTheme', {
      'chat_id': chatId,
      'theme': picked.isEmpty ? null : {'@type': 'inputChatThemeEmoji', 'name': picked},
    });
  } catch (e) {
    if (context.mounted) showSnack(context, describeError(e));
  }
}

Gradient _gradient(List<Color> colors, Color fallback) => LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: switch (colors.length) {
    0 => [fallback, fallback],
    1 => [colors.first, colors.first],
    _ => colors,
  },
);

/// The background of a themed chat: its colours, top left to bottom right.
Widget chatThemeBackdrop(List<Color> colors) => DecoratedBox(decoration: BoxDecoration(gradient: _gradient(colors, Colors.transparent)));
