// Premium tools for the demo: Telegram Business (opening hours, greeting and
// away messages, quick replies, chat links), boosts and the emoji status.
// Plays Telegram's side; the account only gets to use them once it has Premium.
import 'dart:async';

import '../td/td_json.dart';
import 'demo_emoji.dart';

class DemoBusiness {
  DemoBusiness(this._emit, this._now);

  final void Function(Json update) _emit;
  final int _now;

  /// The account's `businessInfo`, as set.
  final Json info = {'@type': 'businessInfo'};

  final Map<int, Json> _shortcuts = {};
  final Map<int, List<Json>> _messages = {};
  int _nextShortcut = 1, _nextMessage = 1;
  final List<Json> _links = [];
  final Map<int, List<int>> _boosted = {};

  static const handled = {
    'setBusinessLocation',
    'setBusinessOpeningHours',
    'setBusinessGreetingMessageSettings',
    'setBusinessAwayMessageSettings',
    'setBusinessStartPage',
    'getTimeZones',
    'loadQuickReplyShortcuts',
    'loadQuickReplyShortcutMessages',
    'checkQuickReplyShortcutName',
    'addQuickReplyShortcutMessage',
    'deleteQuickReplyShortcutMessages',
    'deleteQuickReplyShortcut',
    'setQuickReplyShortcutName',
    'getBusinessChatLinks',
    'createBusinessChatLink',
    'deleteBusinessChatLink',
    'getChatBoostStatus',
    'getAvailableChatBoostSlots',
    'boostChat',
    'getDefaultEmojiStatuses',
    'getRecentEmojiStatuses',
  };

  /// One quick reply to start with.
  void seed() => _add('thanks', '谢谢！收到了，我稍后回复你。');

  Json _add(String name, String text) {
    var shortcut = _shortcuts.values.where((s) => s.s('name') == name).firstOrNull;
    if (shortcut == null) {
      final id = _nextShortcut++;
      shortcut = _shortcuts[id] = {'@type': 'quickReplyShortcut', 'id': id, 'name': name, 'message_count': 0};
      _messages[id] = [];
    }
    final message = {
      '@type': 'quickReplyMessage',
      'id': _nextMessage++ << 20,
      'can_be_edited': true,
      'content': {
        '@type': 'messageText',
        'text': {'@type': 'formattedText', 'text': text, 'entities': const <Json>[]},
      },
    };
    _messages[shortcut.i('id')]!.add(message);
    _refresh(shortcut.i('id'));
    return message;
  }

  void _refresh(int id) {
    final shortcut = _shortcuts[id]!;
    final messages = _messages[id]!;
    shortcut['message_count'] = messages.length;
    shortcut['first_message'] = messages.firstOrNull;
    final copy = Map<String, dynamic>.from(shortcut);
    Timer.run(() {
      _emit({'@type': 'updateQuickReplyShortcut', 'shortcut': copy});
      _emit({'@type': 'updateQuickReplyShortcuts', 'shortcut_ids': _shortcuts.keys.toList()});
      _emit({
        '@type': 'updateQuickReplyShortcutMessages',
        'shortcut_id': id,
        'messages': [for (final m in _messages[id]!) Map<String, dynamic>.from(m)],
      });
    });
  }

  /// The messages of quick reply [id], for sending into a chat.
  List<Json> messagesOf(int id) => _messages[id] ?? const [];

  FutureOr<Json> handle(String type, Json params, {required bool premium}) {
    const ok = <String, dynamic>{'@type': 'ok'};
    void needPremium() {
      if (!premium) throw TdError(400, 'PREMIUM_ACCOUNT_REQUIRED');
    }

    switch (type) {
      case 'setBusinessLocation':
        needPremium();
        info['location'] = params['location'];
        return ok;
      case 'setBusinessOpeningHours':
        needPremium();
        info['opening_hours'] = params['opening_hours'];
        return ok;
      case 'setBusinessGreetingMessageSettings':
        needPremium();
        info['greeting_message_settings'] = params['greeting_message_settings'];
        return ok;
      case 'setBusinessAwayMessageSettings':
        needPremium();
        info['away_message_settings'] = params['away_message_settings'];
        return ok;
      case 'setBusinessStartPage':
        needPremium();
        final page = params.o('start_page');
        info['start_page'] = page == null ? null : {'@type': 'businessStartPage', 'title': page.s('title'), 'message': page.s('message')};
        return ok;
      case 'getTimeZones':
        return {
          '@type': 'timeZones',
          'time_zones': [
            for (final (id, name, offset) in [
              ('Asia/Shanghai', '北京时间', 8 * 3600),
              ('Asia/Tokyo', '东京', 9 * 3600),
              ('Europe/London', '伦敦', 0),
              ('America/New_York', '纽约', -5 * 3600),
            ])
              {'@type': 'timeZone', 'id': id, 'name': name, 'utc_time_offset': offset},
          ],
        };
      case 'loadQuickReplyShortcuts':
        for (final id in _shortcuts.keys) {
          _refresh(id);
        }
        return ok;
      case 'loadQuickReplyShortcutMessages':
        if (_shortcuts.containsKey(params.i('shortcut_id'))) _refresh(params.i('shortcut_id'));
        return ok;
      case 'checkQuickReplyShortcutName':
        if (!RegExp(r'^[\p{L}\p{N}_]{1,32}$', unicode: true).hasMatch(params.s('name'))) throw TdError(400, 'SHORTCUT_INVALID');
        return ok;
      case 'addQuickReplyShortcutMessage':
        needPremium();
        final content = params.o('input_message_content');
        return _add(params.s('shortcut_name'), content?.o('text')?.s('text') ?? '');
      case 'deleteQuickReplyShortcutMessages':
        final id = params.i('shortcut_id');
        final ids = params.li('message_ids');
        _messages[id]?.removeWhere((m) => ids.contains(m.i('id')));
        if (_shortcuts.containsKey(id)) _refresh(id);
        return ok;
      case 'deleteQuickReplyShortcut':
        final id = params.i('shortcut_id');
        _shortcuts.remove(id);
        _messages.remove(id);
        Timer.run(() {
          _emit({'@type': 'updateQuickReplyShortcutDeleted', 'shortcut_id': id});
          _emit({'@type': 'updateQuickReplyShortcuts', 'shortcut_ids': _shortcuts.keys.toList()});
        });
        return ok;
      case 'setQuickReplyShortcutName':
        final id = params.i('shortcut_id');
        _shortcuts[id]?['name'] = params.s('name');
        if (_shortcuts.containsKey(id)) _refresh(id);
        return ok;
      case 'getBusinessChatLinks':
        return {
          '@type': 'businessChatLinks',
          'links': [for (final l in _links) Map<String, dynamic>.from(l)],
        };
      case 'createBusinessChatLink':
        needPremium();
        final input = params.o('link_info') ?? const <String, dynamic>{};
        final link = {
          '@type': 'businessChatLink',
          'link': 'https://t.me/m/demo${_links.length + 1}',
          'text': input['text'],
          'title': input.s('title'),
          'view_count': 0,
        };
        _links.add(link);
        return link;
      case 'deleteBusinessChatLink':
        _links.removeWhere((l) => l.s('link') == params.s('link'));
        return ok;
      case 'getChatBoostStatus':
        final mine = _boosted[params.i('chat_id')] ?? const <int>[];
        final count = 14 + mine.length;
        return {
          '@type': 'chatBoostStatus',
          'boost_url': 'https://t.me/boost/demo${params.i('chat_id').abs()}',
          'applied_slot_ids': mine,
          'level': count >= 20 ? 3 : 2,
          'boost_count': count,
          'current_level_boost_count': count >= 20 ? 20 : 10,
          'next_level_boost_count': count >= 20 ? 30 : 20,
          'premium_member_count': 1830,
          'premium_member_percentage': 3.6,
          'prepaid_giveaways': const <Json>[],
        };
      case 'getAvailableChatBoostSlots':
        return {'@type': 'chatBoostSlots', 'slots': _slots()};
      case 'boostChat':
        needPremium();
        for (final slot in params.li('slot_ids')) {
          for (final list in _boosted.values) {
            list.remove(slot);
          }
          (_boosted[params.i('chat_id')] ??= []).add(slot);
        }
        return {'@type': 'chatBoostSlots', 'slots': _slots()};
      case 'getDefaultEmojiStatuses':
        return {
          '@type': 'emojiStatusCustomEmojis',
          'custom_emoji_ids': [for (final id in DemoEmoji.plain.keys) '$id'],
        };
      case 'getRecentEmojiStatuses':
        return {'@type': 'emojiStatuses', 'emoji_statuses': const <Json>[]};
    }
    return ok;
  }

  List<Json> _slots() => [
    for (final slot in [1, 2, 3, 4])
      {
        '@type': 'chatBoostSlot',
        'slot_id': slot,
        'currently_boosted_chat_id': _boosted.entries.where((e) => e.value.contains(slot)).firstOrNull?.key ?? 0,
        'start_date': _now,
        'expiration_date': _now + 30 * 86400,
        'cooldown_until_date': 0,
      },
  ];
}
