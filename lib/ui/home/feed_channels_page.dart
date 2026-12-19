import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/format.dart';
import '../../core/session.dart';
import '../../core/stores.dart';
import '../../l10n/l10n.dart';
import '../../td/td_json.dart';
import '../widgets/grouped.dart';
import '../widgets/td_widgets.dart';

/// Which subscribed channels show in 发现: a switch for each. One switched off
/// stays subscribed and reads as before in the chat list; only this timeline
/// leaves it out.
class FeedChannelsPage extends StatelessWidget {
  const FeedChannelsPage({super.key, required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    const key = ChatListKey.main();
    return ListenableBuilder(
      listenable: Listenable.merge([App.settings, session.chats.listListenable(key)]),
      builder: (context, _) {
        final channels = [
          for (final id in session.chats.ordered(key))
            if (session.chats[id] case final chat? when isChannelChat(chat)) chat,
        ];
        final hidden = App.settings.feedHidden;
        final anyHidden = channels.any((c) => hidden.contains(c.i('id')));
        return GroupedScaffold(
          title: Text(tr('发现里的频道')),
          actions: [
            // One tap for the whole list, whichever way most of it has to go.
            if (channels.isNotEmpty)
              TextButton(
                onPressed: () {
                  for (final c in channels) {
                    App.settings.setFeedShown(c.i('id'), anyHidden);
                  }
                },
                child: Text(anyHidden ? tr('全部开启') : tr('全部关闭')),
              ),
          ],
          body: channels.isEmpty
              ? CenteredMessage(icon: Icons.campaign_outlined, title: tr('你还没有订阅频道'))
              : ListView(
                  padding: EdgeInsets.only(bottom: 32 + MediaQuery.paddingOf(context).bottom),
                  children: [
                    SettingsGroup(
                      // Lines start under the names, past the avatars.
                      dividerIndent: 64,
                      children: [
                        for (final c in channels)
                          SettingsRow(
                            key: ValueKey(c.i('id')),
                            leading: ChatAvatar(session: session, chatId: c.i('id'), size: 36),
                            title: chatTitle(session, c),
                            trailing: Switch.adaptive(value: !hidden.contains(c.i('id')), onChanged: (on) => App.settings.setFeedShown(c.i('id'), on)),
                            onTap: () => App.settings.setFeedShown(c.i('id'), hidden.contains(c.i('id'))),
                          ),
                      ],
                    ),
                  ],
                ),
        );
      },
    );
  }
}
