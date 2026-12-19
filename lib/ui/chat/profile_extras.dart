// More of a profile: the gifts someone has been given (礼物), shown on their
// profile, and channels like this one (相似频道).
import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../../core/session.dart';
import '../../l10n/l10n.dart';
import '../../td/td_json.dart';
import '../home/chat_list.dart';
import '../widgets/td_widgets.dart';
import 'message_content.dart';
import '../widgets/glass.dart';
import '../widgets/design.dart';

/// The gift itself (`gift` or `upgradedGift`) of a `receivedGift`, its picture,
/// and its name.
(Json?, String) _giftLook(Json received) {
  final sent = received.o('gift');
  if (sent?.type == 'sentGiftUpgraded') {
    final g = sent!.o('gift') ?? const <String, dynamic>{};
    return (g.o('model')?.o('sticker'), '${g.s('title')} #${g.i('number')}');
  }
  final g = sent?.o('gift') ?? const <String, dynamic>{};
  return (g.o('sticker'), tr('{n} 颗星星的礼物', {'n': g.i('star_count')}));
}

/// The gifts [owner] (a `MessageSender`) shows on their profile. On one's own,
/// each can be hidden or shown, or turned into Stars.
class ReceivedGiftsPage extends StatefulWidget {
  const ReceivedGiftsPage({super.key, required this.session, required this.owner, this.mine = false});

  final Session session;
  final Json owner;
  final bool mine;

  @override
  State<ReceivedGiftsPage> createState() => _ReceivedGiftsPageState();
}

class _ReceivedGiftsPageState extends State<ReceivedGiftsPage> {
  Session get _s => widget.session;
  List<Json>? _gifts;
  int _total = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await _s.send('getReceivedGifts', {
        'business_connection_id': '',
        'owner_id': widget.owner,
        'collection_id': 0,
        'exclude_unsaved': false,
        'exclude_saved': false,
        'exclude_unlimited': false,
        'exclude_upgradable': false,
        'exclude_non_upgradable': false,
        'exclude_upgraded': false,
        'exclude_without_colors': false,
        'exclude_hosted': false,
        'sort_by_price': false,
        'offset': '',
        'limit': 100,
      });
      if (!mounted) return;
      setState(() {
        _gifts = r.l('gifts');
        _total = r.i('total_count');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _gifts = const []);
      showSnack(context, describeError(e));
    }
  }

  Future<void> _details(Json g) async {
    final (sticker, name) = _giftLook(g);
    final sender = g.o('sender_id');
    final text = g.o('text')?.s('text') ?? '';
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) {
        final scheme = Theme.of(context).colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (sticker != null) StickerContent(session: _s, sticker: sticker, size: 120),
                const SizedBox(height: 8),
                Text(name, style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
                const SizedBox(height: 4),
                Text(
                  [
                    if (sender != null && !g.b('is_private')) tr('来自 {name}', {'name': senderName(_s, sender)}) else tr('匿名送出'),
                    formatFullDate(g.i('date')),
                  ].join(' · '),
                  style: TextStyle(color: scheme.onSurfaceVariant),
                  textAlign: TextAlign.center,
                ),
                if (text.isNotEmpty) ...[const SizedBox(height: 10), Text(text, textAlign: TextAlign.center)],
                if (widget.mine) ...[
                  const SizedBox(height: 16),
                  OutlinedButton(onPressed: () => Navigator.pop(context, 'save'), child: Text(g.b('is_saved') ? tr('在资料里隐藏') : tr('在资料里显示'))),
                  if (g.i('sell_star_count') > 0)
                    TextButton(onPressed: () => Navigator.pop(context, 'sell'), child: Text(tr('换成 {n} 颗星星', {'n': g.i('sell_star_count')}))),
                ],
              ],
            ),
          ),
        );
      },
    );
    if (action == null || !mounted) return;
    try {
      if (action == 'save') {
        await _s.send('toggleGiftIsSaved', {'received_gift_id': g.s('received_gift_id'), 'is_saved': !g.b('is_saved')});
      } else if (action == 'sell') {
        if (!await confirm(
          context,
          tr('把这个礼物换成 {n} 颗星星？', {'n': g.i('sell_star_count')}),
          message: tr('换了以后礼物就没有了，不能撤回。'),
          ok: tr('换成星星'),
          destructive: true,
        )) {
          return;
        }
        await _s.send('sellGift', {'business_connection_id': '', 'received_gift_id': g.s('received_gift_id')});
        if (mounted) showSnack(context, tr('已换成 {n} 颗星星', {'n': g.i('sell_star_count')}));
      }
      await _load();
    } catch (e) {
      if (mounted) showSnack(context, describeError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final gifts = _gifts;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: FloatingAppBar(title: Text(_total > 0 ? tr('礼物（{n}）', {'n': _total}) : tr('礼物'))),
      body: gifts == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : gifts.isEmpty
          ? CenteredMessage(icon: Icons.card_giftcard_outlined, title: tr('还没有礼物'))
          : GridView.builder(
              padding: const EdgeInsets.all(12),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 0.8,
              ),
              itemCount: gifts.length,
              itemBuilder: (context, i) {
                final g = gifts[i];
                final (sticker, _) = _giftLook(g);
                final sender = g.o('sender_id');
                return InkWell(
                  borderRadius: BorderRadius.circular(Radii.large),
                  onTap: () => _details(g),
                  child: Ink(
                    decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(Radii.large)),
                    child: Opacity(
                      // Hidden from the profile: only its owner sees it, faded.
                      opacity: g.b('is_saved') || !widget.mine ? 1 : 0.45,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (sticker != null) StickerContent(session: _s, sticker: sticker, size: 72) else const Icon(Icons.card_giftcard, size: 48),
                          const SizedBox(height: 6),
                          Text(
                            sender == null || g.b('is_private') ? tr('匿名') : senderName(_s, sender),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

/// Channels Telegram finds like [chatId]: to open, and join from there.
class SimilarChannelsPage extends StatefulWidget {
  const SimilarChannelsPage({super.key, required this.session, required this.chatId});

  final Session session;
  final int chatId;

  @override
  State<SimilarChannelsPage> createState() => _SimilarChannelsPageState();
}

class _SimilarChannelsPageState extends State<SimilarChannelsPage> {
  List<int>? _ids;

  @override
  void initState() {
    super.initState();
    widget.session
        .send('getChatSimilarChats', {'chat_id': widget.chatId})
        .then(
          (r) => mounted ? setState(() => _ids = r.li('chat_ids')) : null,
          onError: (Object e) {
            if (!mounted) return;
            setState(() => _ids = const []);
            showSnack(context, describeError(e));
          },
        );
  }

  @override
  Widget build(BuildContext context) {
    final ids = _ids;
    final s = widget.session;
    return Scaffold(
      appBar: FloatingAppBar(title: Text(tr('相似频道'))),
      body: ids == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : ids.isEmpty
          ? CenteredMessage(icon: Icons.podcasts, title: tr('没有找到相似的频道'))
          : ListView(
              children: [
                for (final id in ids)
                  ListenableBuilder(
                    listenable: s.chats.chatListenable(id),
                    builder: (context, _) {
                      final chat = s.chats[id];
                      final type = chat?.o('type');
                      final members = type?.type == 'chatTypeSupergroup' ? s.users.supergroups[type!.i('supergroup_id')]?.i('member_count') ?? 0 : 0;
                      return ListTile(
                        leading: ChatAvatar(session: s, chatId: id, size: 44),
                        title: Text(chat?.s('title') ?? '…', maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: members > 0 ? Text(memberCountText(members, channel: true)) : null,
                        onTap: () {
                          s.post('openChatSimilarChat', {'chat_id': widget.chatId, 'opened_chat_id': id});
                          openChat(context, s, id);
                        },
                      );
                    },
                  ),
              ],
            ),
    );
  }
}
