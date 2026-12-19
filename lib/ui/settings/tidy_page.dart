// CCGram 净化: switches that put parts of Telegram out of sight for those who
// never use them (the stories, gifts, message effects…). Everything is shown
// until its switch is turned off, and comes back when it is turned on again.
import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/settings.dart';
import '../../l10n/l10n.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';

/// What the row leading here says: how much is put away.
String tidySummary() {
  final away = App.settings.tidiedAway;
  return away == 0 ? tr('全部显示') : tr('已关闭 {n} 项', {'n': away});
}

class TidyPage extends StatelessWidget {
  const TidyPage({super.key});

  /// Each switch: its icon and colour, what it is called, and a word on
  /// what it is, only where the name does not say.
  static (IconData, Color, String, String?) _about(Tidied part) => switch (part) {
    Tidied.stories => (Icons.amp_stories_outlined, TileColors.pink, tr('快拍'), tr('下拉列表时出现的那一排')),
    Tidied.emojiStatus => (Icons.emoji_emotions_outlined, TileColors.orange, tr('表情状态'), tr('名字旁边的小表情')),
    Tidied.searchSuggestions => (Icons.manage_search, TileColors.blue, tr('搜索建议'), tr('常用联系人和最近记录')),
    Tidied.effects => (Icons.auto_awesome_outlined, TileColors.purple, tr('消息特效'), tr('消息附带的动画')),
    Tidied.voiceChats => (Icons.graphic_eq, TileColors.green, tr('语音聊天'), null),
    Tidied.chatThemes => (Icons.palette_outlined, TileColors.teal, tr('聊天主题'), tr('关掉后都用你自己的外观')),
    Tidied.dice => (Icons.casino_outlined, TileColors.indigo, tr('骰子'), null),
    Tidied.attachApps => (Icons.widgets_outlined, TileColors.blue, tr('「更多」里的小程序'), null),
    Tidied.gifts => (Icons.card_giftcard_outlined, TileColors.red, tr('礼物和星星'), tr('送礼物、收到的礼物、星星回应')),
    Tidied.boosts => (Icons.bolt_outlined, TileColors.orange, tr('助力'), null),
    Tidied.similarChannels => (Icons.podcasts, TileColors.teal, tr('相似频道'), null),
    Tidied.business => (Icons.storefront_outlined, TileColors.gray, 'Telegram Business', null),
  };

  Widget _row(Tidied part) {
    final s = App.settings;
    final (icon, color, title, what) = _about(part);
    final on = s.shows(part);
    return SettingsRow(
      icon: icon,
      iconColor: color,
      title: title,
      subtitle: what == null ? null : Text(what),
      trailing: Switch.adaptive(value: on, onChanged: (v) => s.setShown(part, v)),
      onTap: () => s.setShown(part, !on),
    );
  }

  Future<void> _all(BuildContext context, bool shown) async {
    if (!shown && !await confirm(context, tr('关闭这里的全部功能？'), message: tr('只是不再显示，随时可以再打开。'), ok: tr('全部关闭'))) return;
    App.settings.setAllShown(shown);
  }

  @override
  Widget build(BuildContext context) {
    return GroupedScaffold(
      title: Text(tr('CCGram 净化')),
      body: ListenableBuilder(
        listenable: App.settings,
        builder: (context, _) {
          final away = App.settings.tidiedAway;
          return ListView(
            children: [
              SettingsGroup(title: tr('列表和搜索'), children: [_row(Tidied.stories), _row(Tidied.emojiStatus), _row(Tidied.searchSuggestions)]),
              SettingsGroup(
                title: tr('聊天'),
                children: [_row(Tidied.effects), _row(Tidied.chatThemes), _row(Tidied.voiceChats), _row(Tidied.dice), _row(Tidied.attachApps)],
              ),
              SettingsGroup(title: tr('资料页和设置'), children: [_row(Tidied.gifts), _row(Tidied.boosts), _row(Tidied.similarChannels), _row(Tidied.business)]),
              SettingsGroup(
                dividerIndent: 0,
                children: [
                  if (away < Tidied.values.length) SettingsRow(title: tr('全部关闭'), centered: true, onTap: () => _all(context, false)),
                  if (away > 0) SettingsRow(title: tr('全部打开'), centered: true, onTap: () => _all(context, true)),
                ],
              ),
              const SizedBox(height: 32),
            ],
          );
        },
      ),
    );
  }
}
