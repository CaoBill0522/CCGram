// More of Telegram's side for the demo: privacy and archive settings, birthday
// and personal channel, data usage, logging in a computer by QR code, who read a
// message, gifts on profiles, similar channels and shareable folders.
import 'dart:async';

import '../td/td_json.dart';
import 'demo_emoji.dart';

class DemoMore {
  DemoMore({
    required this.emit,
    required this.me,
    required this.now,
    required this.chats,
    required this.messages,
    required this.sessions,
    required this.folders,
    required this.sticker,
    required this.addFolder,
  });

  final void Function(Json update) emit;
  final int me;
  final int now;
  final Map<int, Json> chats;
  final Map<int, List<Json>> messages;
  final List<Json> sessions;
  final Map<int, Json> folders;

  /// A sticker to show for a gift.
  final Json Function(int emojiId) sticker;

  /// Makes a folder of [chatIds] called [name]; answers its id.
  final int Function(String name, List<int> chatIds) addFolder;

  Json readDate = {'@type': 'readDatePrivacySettings', 'show_read_date': true};
  Json newChats = {'@type': 'newChatPrivacySettings', 'allow_new_chats_from_unknown_users': true, 'incoming_paid_message_star_count': 0};
  int autoDelete = 0;
  Json archive = {
    '@type': 'archiveChatListSettings',
    'archive_and_mute_new_chats_from_unknown_users': false,
    'keep_unmuted_chats_archived': true,
    'keep_chats_from_folders_archived': false,
  };
  Json? birthdate;
  int personalChat = 0;
  bool _statsReset = false;
  final List<Json> _folderLinks = [];

  /// Gifts on profiles, by owner.
  late final Map<int, List<Json>> _gifts = {
    2: [
      _gift('g1', from: 3, emoji: DemoEmoji.heart, stars: 50, text: '生日快乐！', ago: 86400 * 40),
      _gift('g2', from: 4, emoji: DemoEmoji.star, stars: 25, ago: 86400 * 3),
    ],
    me: [_gift('g3', from: 2, emoji: DemoEmoji.star, stars: 25, text: '谢谢你帮我搬家 🙏', ago: 86400 * 2, sell: 20)],
  };

  /// What the profiles of [userId] add: birthday, personal channel and gifts.
  Json fullInfoFor(int userId) => {
    if (userId == me && birthdate != null) 'birthdate': birthdate,
    // 林晓彤's birthday is today.
    if (userId == 2) 'birthdate': {'@type': 'birthdate', 'day': DateTime.now().day, 'month': DateTime.now().month, 'year': 1996},
    if (userId == me) 'personal_chat_id': personalChat,
    if (userId == 3) 'personal_chat_id': -1030,
    'gift_count': (_gifts[userId] ?? const <Json>[]).where((g) => userId == me || g.b('is_saved')).length,
  };

  Json _gift(String id, {required int from, required int emoji, required int stars, String text = '', int ago = 0, int sell = 0}) => {
    '@type': 'receivedGift',
    'received_gift_id': id,
    'sender_id': {'@type': 'messageSenderUser', 'user_id': from},
    'text': {'@type': 'formattedText', 'text': text, 'entities': const <Json>[]},
    'is_private': false,
    'is_saved': true,
    'date': now - ago,
    'sell_star_count': sell,
    'gift': {
      '@type': 'sentGiftRegular',
      'gift': {'@type': 'gift', 'id': '${id}0', 'sticker': sticker(emoji), 'star_count': stars},
    },
  };

  static const handled = {
    'getReadDatePrivacySettings',
    'setReadDatePrivacySettings',
    'getNewChatPrivacySettings',
    'setNewChatPrivacySettings',
    'getDefaultMessageAutoDeleteTime',
    'setDefaultMessageAutoDeleteTime',
    'getArchiveChatListSettings',
    'setArchiveChatListSettings',
    'setBirthdate',
    'getSuitablePersonalChats',
    'setPersonalChat',
    'getNetworkStatistics',
    'resetNetworkStatistics',
    'confirmQrCodeAuthentication',
    'toggleSessionCanAcceptCalls',
    'toggleSessionCanAcceptSecretChats',
    'getMessageReadDate',
    'getMessageViewers',
    'getReceivedGifts',
    'toggleGiftIsSaved',
    'sellGift',
    'getChatSimilarChats',
    'openChatSimilarChat',
    'getChatsForChatFolderInviteLink',
    'createChatFolderInviteLink',
    'getChatFolderInviteLinks',
    'deleteChatFolderInviteLink',
    'checkChatFolderInviteLink',
    'addChatFolderByInviteLink',
    'setChatTheme',
    'getTopChats',
    'removeTopChat',
    'getRecentlyFoundChats',
    'addRecentlyFoundChat',
    'clearRecentlyFoundChats',
    'getRecentlyOpenedChats',
  };

  // ---- chat themes and search ----

  static Json _fill(List<int> colors) => colors.length == 1
      ? {'@type': 'backgroundFillSolid', 'color': colors.first}
      : colors.length == 2
      ? {'@type': 'backgroundFillGradient', 'top_color': colors[0], 'bottom_color': colors[1], 'rotation_angle': 0}
      : {'@type': 'backgroundFillFreeformGradient', 'colors': colors};

  static Json _settings(List<int> background, List<int> outgoing, int accent, {bool dark = false}) => {
    '@type': 'themeSettings',
    'base_theme': {'@type': dark ? 'builtInThemeNight' : 'builtInThemeClassic'},
    'accent_color': accent,
    'background': {
      '@type': 'background',
      'id': '0',
      'is_dark': dark,
      'name': '',
      'type': {'@type': 'backgroundTypeFill', 'fill': _fill(background)},
    },
    'outgoing_message_fill': _fill(outgoing),
    'animate_outgoing_message_fill': false,
    'outgoing_message_accent_color': accent,
  };

  /// The themes on offer, named by an emoji.
  Json themesUpdate() => {
    '@type': 'updateEmojiChatThemes',
    'chat_themes': [
      for (final (name, light, dark, outLight, outDark, accent) in [
        ('🏠', [0xF3E6C8, 0xE8C9A0], [0x2A2118, 0x3A2C1E], [0xF7D9A8], [0x8A6A3E], 0xC48A3A),
        ('🐥', [0xFFF4B8, 0xFFE07A], [0x2B2A16, 0x3A3518], [0xFFE680], [0x8C7A26], 0xE0A800),
        ('⛄', [0xDDEBFA, 0xB9D4F0, 0xE9F2FB], [0x15202C, 0x1D2B3B, 0x111A24], [0xBFDCF7], [0x3D6A97], 0x3A8EE6),
        ('💎', [0xE6DDF8, 0xC9B8F0], [0x1E1830, 0x2A2042], [0xD5C4F7], [0x6A4FB0], 0x7B5BD6),
      ])
        {
          '@type': 'emojiChatTheme',
          'name': name,
          'light_settings': _settings(light, outLight, accent),
          'dark_settings': _settings(dark, outDark, accent, dark: true),
        },
    ],
  };

  final List<int> _found = [];
  final List<int> _top = [1002, 1003, 1010];

  FutureOr<Json> handle(String type, Json params, {required bool premium}) {
    const ok = <String, dynamic>{'@type': 'ok'};
    switch (type) {
      case 'getReadDatePrivacySettings':
        return readDate;
      case 'setReadDatePrivacySettings':
        readDate = params.o('settings')!;
        return ok;
      case 'getNewChatPrivacySettings':
        return newChats;
      case 'setNewChatPrivacySettings':
        final settings = params.o('settings')!;
        if (!settings.b('allow_new_chats_from_unknown_users') && !premium) throw TdError(400, 'PREMIUM_ACCOUNT_REQUIRED');
        newChats = settings;
        return ok;
      case 'getDefaultMessageAutoDeleteTime':
        return {'@type': 'messageAutoDeleteTime', 'time': autoDelete};
      case 'setDefaultMessageAutoDeleteTime':
        autoDelete = params.o('message_auto_delete_time')?.i('time') ?? 0;
        return ok;
      case 'getArchiveChatListSettings':
        return archive;
      case 'setArchiveChatListSettings':
        archive = params.o('settings')!;
        return ok;
      case 'setBirthdate':
        birthdate = params.o('birthdate');
        return ok;
      case 'getSuitablePersonalChats':
        return {
          '@type': 'chats',
          'total_count': 1,
          'chat_ids': [-1032],
        };
      case 'setPersonalChat':
        personalChat = params.i('chat_id');
        return ok;
      case 'getNetworkStatistics':
        Json file(String fileType, String network, int sent, int received) => {
          '@type': 'networkStatisticsEntryFile',
          'file_type': {'@type': fileType},
          'network_type': {'@type': network},
          'sent_bytes': _statsReset ? 0 : sent,
          'received_bytes': _statsReset ? 0 : received,
        };
        return {
          '@type': 'networkStatistics',
          'since_date': _statsReset ? now : now - 86400 * 30,
          'entries': [
            file('fileTypeNone', 'networkTypeWiFi', 3200000, 41000000),
            file('fileTypePhoto', 'networkTypeWiFi', 18000000, 260000000),
            file('fileTypeVideo', 'networkTypeWiFi', 52000000, 910000000),
            file('fileTypeNone', 'networkTypeMobile', 800000, 9600000),
            file('fileTypePhoto', 'networkTypeMobile', 2100000, 64000000),
            {
              '@type': 'networkStatisticsEntryCall',
              'network_type': {'@type': 'networkTypeMobile'},
              'sent_bytes': _statsReset ? 0 : 6400000,
              'received_bytes': _statsReset ? 0 : 7100000,
              'duration': 1260.0,
            },
          ],
        };
      case 'resetNetworkStatistics':
        _statsReset = true;
        return ok;
      case 'confirmQrCodeAuthentication':
        if (!params.s('link').startsWith('tg://login?token=')) throw TdError(400, 'AUTH_TOKEN_INVALID');
        final session = {
          '@type': 'session',
          'id': '${sessions.length + 10}',
          'is_current': false,
          'device_type': {'@type': 'sessionDeviceTypeWindows'},
          'application_name': 'Telegram Desktop',
          'application_version': '6.3',
          'is_official_application': true,
          'device_model': 'Desktop',
          'platform': 'Windows',
          'system_version': '11',
          'log_in_date': now,
          'last_active_date': now,
          'location': 'Shanghai, China',
          'can_accept_calls': true,
          'can_accept_secret_chats': true,
        };
        sessions.add(session);
        return session;
      case 'toggleSessionCanAcceptCalls' || 'toggleSessionCanAcceptSecretChats':
        final calls = type == 'toggleSessionCanAcceptCalls';
        final s = sessions.firstWhere((s) => s.s('id') == params.s('session_id'), orElse: () => throw TdError(400, 'SESSION_NOT_FOUND'));
        s[calls ? 'can_accept_calls' : 'can_accept_secret_chats'] = params.b(calls ? 'can_accept_calls' : 'can_accept_secret_chats');
        return ok;
      case 'getMessageReadDate':
        if (!readDate.b('show_read_date')) return {'@type': 'messageReadDateMyPrivacyRestricted'};
        final m = (messages[params.i('chat_id')] ?? const <Json>[]).where((m) => m.i('id') == params.i('message_id')).firstOrNull;
        if (m == null) throw TdError(400, 'MESSAGE_NOT_FOUND');
        if (now - m.i('date') > 7 * 86400) return {'@type': 'messageReadDateTooOld'};
        return {'@type': 'messageReadDateRead', 'read_date': m.i('date') + 300};
      case 'getMessageViewers':
        final m = (messages[params.i('chat_id')] ?? const <Json>[]).where((m) => m.i('id') == params.i('message_id')).firstOrNull;
        final at = m?.i('date') ?? now;
        return {
          '@type': 'messageViewers',
          'viewers': [
            for (final (user, after) in [(3, 60), (4, 240), (2, 900)]) {'@type': 'messageViewer', 'user_id': user, 'view_date': at + after},
          ],
        };
      case 'getReceivedGifts':
        final owner = params.o('owner_id')?.i('user_id') ?? 0;
        final list = [
          for (final g in _gifts[owner] ?? const <Json>[])
            if (owner == me || g.b('is_saved')) Map<String, dynamic>.from(g),
        ];
        return {'@type': 'receivedGifts', 'total_count': list.length, 'gifts': list, 'next_offset': ''};
      case 'toggleGiftIsSaved':
        for (final g in _gifts[me]!) {
          if (g.s('received_gift_id') == params.s('received_gift_id')) g['is_saved'] = params.b('is_saved');
        }
        return ok;
      case 'sellGift':
        _gifts[me]!.removeWhere((g) => g.s('received_gift_id') == params.s('received_gift_id'));
        return ok;
      case 'getChatSimilarChats':
        final similar = [
          for (final id in [-1030, -1032, -1033])
            if (id != params.i('chat_id')) id,
        ];
        return {'@type': 'chats', 'total_count': similar.length, 'chat_ids': similar};
      case 'openChatSimilarChat':
        return ok;
      case 'getChatsForChatFolderInviteLink':
        final folder = folders[params.i('chat_folder_id')];
        final ids = [
          for (final id in folder?.li('included_chat_ids') ?? const <int>[])
            if (chats[id]?.o('type')?.type == 'chatTypeSupergroup' || chats[id]?.o('type')?.type == 'chatTypeBasicGroup') id,
        ];
        return {'@type': 'chats', 'total_count': ids.length, 'chat_ids': ids};
      case 'createChatFolderInviteLink':
        final link = {
          '@type': 'chatFolderInviteLink',
          'invite_link': 'https://t.me/addlist/demo${_folderLinks.length + 1}',
          'name': params.s('name'),
          'chat_ids': params.li('chat_ids'),
          'folder': params.i('chat_folder_id'),
        };
        _folderLinks.add(link);
        return link;
      case 'getChatFolderInviteLinks':
        return {
          '@type': 'chatFolderInviteLinks',
          'invite_links': [
            for (final l in _folderLinks)
              if (l.i('folder') == params.i('chat_folder_id')) l,
          ],
        };
      case 'deleteChatFolderInviteLink':
        _folderLinks.removeWhere((l) => l.s('invite_link') == params.s('invite_link'));
        return ok;
      case 'checkChatFolderInviteLink':
        if (!params.s('invite_link').contains('addlist/')) throw TdError(400, 'INVITE_SLUG_INVALID');
        return {
          '@type': 'chatFolderInviteLinkInfo',
          'chat_folder_info': {
            '@type': 'chatFolderInfo',
            'id': 0,
            'name': {
              '@type': 'chatFolderName',
              'text': {'@type': 'formattedText', 'text': 'Flutter 圈', 'entities': const <Json>[]},
            },
          },
          // Not in 科技日报 评论区 yet; already in Flutter 中文交流群.
          'missing_chat_ids': [-1034],
          'added_chat_ids': [-1031],
        };
      case 'addChatFolderByInviteLink':
        addFolder('Flutter 圈', [...params.li('chat_ids'), -1031]);
        return ok;
      case 'setChatTheme':
        final chatId = params.i('chat_id');
        final input = params.o('theme');
        final theme = input == null ? null : {'@type': 'chatThemeEmoji', 'name': input.s('name')};
        chats[chatId]?['theme'] = theme;
        Timer.run(() => emit({'@type': 'updateChatTheme', 'chat_id': chatId, 'theme': theme}));
        return ok;
      case 'getTopChats':
        return {'@type': 'chats', 'total_count': _top.length, 'chat_ids': _top};
      case 'removeTopChat':
        _top.remove(params.i('chat_id'));
        return ok;
      case 'getRecentlyFoundChats':
        return {'@type': 'chats', 'total_count': _found.length, 'chat_ids': _found};
      case 'addRecentlyFoundChat':
        _found
          ..remove(params.i('chat_id'))
          ..insert(0, params.i('chat_id'));
        return ok;
      case 'clearRecentlyFoundChats':
        _found.clear();
        return ok;
      case 'getRecentlyOpenedChats':
        return {
          '@type': 'chats',
          'total_count': 3,
          'chat_ids': [-1031, 1010, -1030],
        };
    }
    return ok;
  }
}
