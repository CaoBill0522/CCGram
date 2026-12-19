// Telegram's chat themes (聊天主题): set in a private chat, seen by both
// sides. Each has light and dark settings: the colour of sent bubbles and
// the background behind the messages.
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../td/td_json.dart';

class ChatThemeStore extends ChangeNotifier {
  /// The themes on offer (`emojiChatTheme`), named by an emoji.
  List<Json> themes = const [];

  void handle(Json u) {
    if (u.type != 'updateEmojiChatThemes') return;
    themes = u.l('chat_themes');
    notifyListeners();
  }

  Json? byName(String name) => themes.where((t) => t.s('name') == name).firstOrNull;

  /// The `themeSettings` [chatTheme] (a chat's `ChatTheme`) has now, if any.
  Json? settingsFor(Json? chatTheme, {required bool dark}) {
    final key = dark ? 'dark_settings' : 'light_settings';
    return switch (chatTheme?.type) {
      'chatThemeEmoji' => byName(chatTheme!.s('name'))?.o(key),
      'chatThemeGift' => chatTheme!.o('gift_theme')?.o(key),
      _ => null,
    };
  }
}

Color _rgb(int v) => Color(0xFF000000 | (v & 0xFFFFFF));

/// The colours of a `BackgroundFill`, top to bottom.
List<Color> fillColors(Json? fill) => switch (fill?.type) {
  'backgroundFillSolid' => [_rgb(fill!.i('color'))],
  'backgroundFillGradient' => [_rgb(fill!.i('top_color')), _rgb(fill.i('bottom_color'))],
  'backgroundFillFreeformGradient' => [for (final c in fill!.li('colors')) _rgb(c)],
  _ => const [],
};

/// The colour of sent bubbles in [settings] (the top one of a gradient).
Color? themeOutgoingColor(Json settings) {
  final colors = fillColors(settings.o('outgoing_message_fill'));
  return colors.isEmpty ? null : colors.first;
}

/// The colours behind the messages in [settings]: its background's fill.
List<Color> themeBackgroundColors(Json settings) {
  final type = settings.o('background')?.o('type');
  return fillColors(type?.o('fill'));
}
