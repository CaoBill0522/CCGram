import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:image/image.dart' as img;

import '../core/app_version.dart';
import '../core/review_account.dart';
import '../core/calls.dart';
import '../core/payments.dart';
import '../core/device_location.dart';
import '../core/native_call_engine.dart';
import '../td/td_client.dart';
import '../td/td_json.dart';
import 'demo_business.dart';
import 'demo_emoji.dart';
import 'demo_group_call.dart';
import 'demo_more.dart';
import 'demo_stats.dart';

export 'demo_group_call.dart' show DemoGroupCallEngine;

/// Run with `--dart-define=CCGRAM_DEMO=true` to browse the UI with canned data and
/// no Telegram account. Nothing is sent anywhere in this mode.
const kDemoMode = bool.fromEnvironment('CCGRAM_DEMO');

/// With `--dart-define=CCGRAM_DEMO_AUTH=password` the demo starts at the two-step
/// verification screen instead of logged in (the demo password is `Demo-123`).
const kDemoAuthStep = String.fromEnvironment('CCGRAM_DEMO_AUTH');

/// With `--dart-define=CCGRAM_DEMO_GIF=/path/to/clip.mp4` (a path the simulator can
/// read) one chat gets a GIF message backed by that file, to check inline playback.
const kDemoGif = String.fromEnvironment('CCGRAM_DEMO_GIF');

/// With `--dart-define=CCGRAM_DEMO_GIFS=/a.mp4,/b.mp4` the GIF panel's GIFs play
/// those clips, in turn; otherwise they never finish downloading.
const kDemoGifs = String.fromEnvironment('CCGRAM_DEMO_GIFS');

/// With `--dart-define=CCGRAM_DEMO_WEBM=/path/to/sticker.webm` the same chat gets a
/// video sticker backed by that file, to check the WebM decoder.
const kDemoWebm = String.fromEnvironment('CCGRAM_DEMO_WEBM');

/// With `--dart-define=CCGRAM_DEMO_PHOTOS=/a.jpg,/b.jpg` (paths the simulator can
/// read) the demo's photos show those pictures, in turn, and with
/// `CCGRAM_DEMO_VIDEO=/path/to/clip.mp4` its videos play that clip: to try the
/// full-screen viewer, which otherwise has nothing to download.
const kDemoPhotos = String.fromEnvironment('CCGRAM_DEMO_PHOTOS');
const kDemoVideo = String.fromEnvironment('CCGRAM_DEMO_VIDEO');

/// With `--dart-define=CCGRAM_DEMO_SPAM_LIMITED=true`, the demo @SpamBot answers as it
/// does to a limited account.
const kDemoSpamLimited = bool.fromEnvironment('CCGRAM_DEMO_SPAM_LIMITED');

/// With `--dart-define=CCGRAM_DEMO_SYSTEM_CALLS=true` incoming demo calls (send
/// `/call` in a private chat) go to the system's call screen, as in the real app.
const kDemoSystemCalls = bool.fromEnvironment('CCGRAM_DEMO_SYSTEM_CALLS');

/// A tiny in-memory stand-in for TDLib: a few users, chats and messages of every kind.
/// With `--dart-define=CCGRAM_DEMO_TWO_ACCOUNTS=true` the demo has a second account
/// that finishes loading a few seconds late and never announces its own user, the
/// way a background account can behave. Used to check the account switcher.
const kDemoTwoAccounts = bool.fromEnvironment('CCGRAM_DEMO_TWO_ACCOUNTS');

String? usernameOfDemo(Json user) {
  final list = user.o('usernames')?['active_usernames'];
  return list is List && list.isNotEmpty ? (list.first as String).toLowerCase() : null;
}

class DemoBackend {
  DemoBackend({this.myName = '我', this.announceMe = true, this.reviewSignIn = false}) {
    client = TdClient.fake(_handle);
    // A phone somewhere in Shanghai, without asking for the real one.
    DeviceLocation.override ??= () async => {'@type': 'location', 'latitude': 31.2304, 'longitude': 121.4737, 'horizontal_accuracy': 12.0};
    // Cards never leave the demo: Stripe's test numbers work, its decline one is declined.
    CardTokenizer.override ??= (provider, card) async {
      if (card.number == '4000000000000002') throw CardTokenException('Your card was declined.');
      return (data: jsonEncode({'type': 'card', 'id': 'tok_demo_${card.last4}'}), title: card.title);
    };
  }

  final String myName;

  /// Whether `updateUser` is sent for the account's own user while seeding.
  final bool announceMe;

  /// Opened from the App Review number: it waits for the review code before
  /// it is signed in.
  final bool reviewSignIn;

  void _waitForReviewCode() => client.emit({
    '@type': 'updateAuthorizationState',
    'authorization_state': {
      '@type': 'authorizationStateWaitCode',
      'code_info': {
        '@type': 'authenticationCodeInfo',
        'phone_number': ReviewAccount.phone,
        'type': {'@type': 'authenticationCodeTypeSms', 'length': ReviewAccount.code.length},
        'timeout': 0,
      },
    },
  });

  late final TdClient client;

  static const _me = 1;
  final Map<int, Json> _chats = {};

  /// Everyone except the account itself, and who of them is in the contact list.
  final Map<int, Json> _people = {};
  final Set<int> _contacts = {2, 3, 4, 6};

  void _setContact(int id, bool contact, {String? first, String? last}) {
    final u = _people[id];
    if (u == null) throw TdError(400, 'USER_ID_INVALID');
    contact ? _contacts.add(id) : _contacts.remove(id);
    u['is_contact'] = contact;
    if (first != null) u['first_name'] = first;
    if (last != null) u['last_name'] = last;
    Timer.run(() => client.emit({'@type': 'updateUser', 'user': Map<String, dynamic>.from(u)}));
  }

  late final Json _meUser = _user(_me, myName, '', username: 'ccgram_demo', status: 'userStatusOnline')
    ..['profile_photo'] = {
      '@type': 'profilePhoto',
      'id': '1',
      'small': _file(4000)..['remote'] = {'@type': 'remoteFile', 'id': 'AQADBQADq6cxG5YV8Uly'},
    };
  String _bio = '喜欢徒步和摄影 🏔️';
  String _pendingPhone = '';
  final Map<String, List<Json>> _privacyRules = {
    'userPrivacySettingShowPhoneNumber': [
      {'@type': 'userPrivacySettingRuleRestrictAll'},
    ],
    'userPrivacySettingShowStatus': [
      {
        '@type': 'userPrivacySettingRuleRestrictUsers',
        'user_ids': [4],
      },
      {'@type': 'userPrivacySettingRuleAllowContacts'},
    ],
  };
  final List<int> _blockedUsers = [6];
  int _accountTtl = 365;
  final Map<String, Json> _scopeNotifications = {};
  String _groupDescription = '周末一起爬山的小群';
  String _groupLink = '';
  late final List<Json> _groupMembers = [
    _groupMember(1, 'chatMemberStatusCreator'),
    _groupMember(3, 'chatMemberStatusAdministrator'),
    for (final id in [2, 4, 6]) _groupMember(id, 'chatMemberStatusMember'),
  ];

  Json _groupMember(int userId, String status) => {
    '@type': 'chatMember',
    'member_id': {'@type': 'messageSenderUser', 'user_id': userId},
    'status': {'@type': status},
  };
  String _password = '';
  String _passwordHint = '';
  String _recoveryEmail = '';

  /// A recovery email waiting for its code, with the password change that depends on it.
  ({String email, String? password, String hint})? _pendingRecovery;

  Json _passwordState() => {
    '@type': 'passwordState',
    'has_password': _password.isNotEmpty,
    'password_hint': _passwordHint,
    'has_recovery_email_address': _recoveryEmail.isNotEmpty,
    if (_pendingRecovery != null)
      'recovery_email_address_code_info': {
        '@type': 'emailAddressAuthenticationCodeInfo',
        'email_address_pattern': _maskEmail(_pendingRecovery!.email),
        'length': 6,
      },
  };

  static String _maskEmail(String email) {
    final at = email.indexOf('@');
    return at <= 1 ? email : '${email[0]}***${email.substring(at)}';
  }

  void _checkDemoPassword(String given) {
    if (given != _password) throw TdError(400, 'PASSWORD_HASH_INVALID');
  }

  int _ttlDays = 180;
  late final List<Json> _sessions = [
    _session(1, 'iPhone 17 Pro Max', 'CCGram', appVersion, 'sessionDeviceTypeIphone', 'iOS', '27.0', current: true),
    _session(2, 'MacBook Pro', 'Telegram macOS', '11.9', 'sessionDeviceTypeMac', 'macOS', '27.0', ago: 3600, official: true),
    _session(
      3,
      'Chrome 157',
      'Telegram Web',
      '2.1 K',
      'sessionDeviceTypeChrome',
      'Windows',
      '',
      ago: 86400 * 3,
      official: true,
      location: 'Tokyo, Japan',
      unconfirmed: true,
    ),
    _session(4, 'Pixel 9', 'Telegram Android', '11.8.2', 'sessionDeviceTypeAndroid', 'Android', '16', ago: 86400 * 20, official: true),
  ];

  /// Who read it, and replacing its picture: for this account's own messages.
  Json _readProperties(int chatId, int messageId) {
    final m = (_messages[chatId] ?? const <Json>[]).where((m) => m.i('id') == messageId).firstOrNull;
    if (m == null || !m.b('is_outgoing') || m.b('is_channel_post')) return const {};
    final kind = _chats[chatId]?.o('type')?.type;
    final content = m.o('content')?.type;
    return {
      'can_get_read_date': kind == 'chatTypePrivate' && chatId != 1001,
      'can_get_viewers': kind == 'chatTypeBasicGroup',
      'can_edit_media': content == 'messagePhoto' || content == 'messageVideo',
    };
  }

  Json _session(
    int id,
    String model,
    String app,
    String version,
    String type,
    String platform,
    String system, {
    bool current = false,
    int ago = 0,
    bool official = false,
    String location = 'Shanghai, China',
    bool unconfirmed = false,
  }) => {
    '@type': 'session',
    'id': '$id',
    'is_current': current,
    'is_unconfirmed': unconfirmed,
    'device_type': {'@type': type},
    'application_name': app,
    'application_version': version,
    'is_official_application': official,
    'device_model': model,
    'platform': platform,
    'system_version': system,
    'can_accept_calls': true,
    'can_accept_secret_chats': true,
    'log_in_date': _now - ago - 86400 * 30,
    'last_active_date': _now - ago,
    'ip_address': '203.0.113.${id * 7}',
    'location': location,
  };

  void _emitMe() => Timer.run(() => client.emit({'@type': 'updateUser', 'user': Map<String, dynamic>.from(_meUser)}));
  final Map<int, List<Json>> _messages = {}; // newest first

  /// Channel posts with comments: the post's id to its thread in the discussion
  /// group (the group's id and the id of the post's copy there).
  final Map<int, (int chat, int starter)> _threads = {};

  /// What the GIF search bot knows: each GIF with the words it is found by.
  late final List<(String words, Json animation)> _gifs = () {
    final clips = kDemoGifs.split(',').where((p) => p.isNotEmpty).toList();
    var turn = 0;
    Json gif(String name, int w, int h) => {
      '@type': 'animation',
      'duration': 3,
      'width': w,
      'height': h,
      'file_name': '$name.mp4',
      'mime_type': 'video/mp4',
      'animation': clips.isEmpty ? _file(400000) : _localFile(clips[turn++ % clips.length], 400000),
    };
    return [
      ('猫 cat 可爱', gif('cat', 480, 360)),
      ('狗 dog 可爱', gif('dog', 480, 480)),
      ('点赞 👍 好 ok', gif('thumbs', 400, 300)),
      ('哈哈 笑 lol', gif('laugh', 480, 270)),
      ('鼓掌 👏 厉害', gif('clap', 480, 360)),
      ('晚安 睡觉 night', gif('night', 360, 360)),
      ('加油 冲 go', gif('go', 480, 300)),
      ('惊讶 😮 wow', gif('wow', 400, 400)),
      ('跳舞 dance 开心', gif('dance', 320, 400)),
      ('谢谢 thanks', gif('thanks', 480, 360)),
    ];
  }();

  /// The account's saved GIFs, newest first.
  late final List<Json> _savedGifs = [_gifs[2].$2, _gifs[0].$2];

  Json? _gifByFile(int fileId) {
    for (final (_, a) in _gifs) {
      if (a.o('animation')?.i('id') == fileId) return a;
    }
    for (final list in _messages.values) {
      for (final m in list) {
        final a = m.o('content')?.o('animation');
        if (a?.o('animation')?.i('id') == fileId) return a;
      }
    }
    return null;
  }

  int _nextId = 1 << 22;
  int _fileId = 100;
  final int _now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

  Json _text(String text, [List<Json> entities = const []]) => {'@type': 'formattedText', 'text': text, 'entities': entities};

  Json _entity(int offset, int length, String type, [Json extra = const {}]) => {
    '@type': 'textEntity',
    'offset': offset,
    'length': length,
    'type': {'@type': type, ...extra},
  };

  Json _file(int size) => {
    '@type': 'file',
    'id': _fileId++,
    'size': size,
    'expected_size': size,
    'local': {
      '@type': 'localFile',
      'path': '',
      'can_be_downloaded': true,
      'is_downloading_active': false,
      'is_downloading_completed': false,
      'downloaded_size': 0,
    },
    'remote': {'@type': 'remoteFile', 'id': 'x', 'is_uploading_completed': true},
  };

  int _photoTurn = 0;

  /// A photo's file: one of [kDemoPhotos] when given, else one that never downloads.
  Json _photoFile(int size) {
    final paths = kDemoPhotos.split(',').where((p) => p.isNotEmpty).toList();
    return paths.isEmpty ? _file(size) : _localFile(paths[_photoTurn++ % paths.length], size);
  }

  Json _videoFile(int size) => kDemoVideo.isEmpty ? _file(size) : _localFile(kDemoVideo, size);

  /// A file that is already on disk, as TDLib describes one picked for sending.
  Json _localFile(String path, int size, {bool uploading = false}) => {
    '@type': 'file',
    'id': _fileId++,
    'size': size,
    'expected_size': size,
    'local': {
      '@type': 'localFile',
      'path': path,
      'can_be_downloaded': true,
      'is_downloading_active': false,
      'is_downloading_completed': true,
      'downloaded_size': size,
    },
    'remote': {'@type': 'remoteFile', 'id': '', 'is_uploading_active': uploading, 'is_uploading_completed': !uploading, 'uploaded_size': 0},
  };

  /// Plays back what TDLib does for an outgoing media message: upload progress on the
  /// file, then the message is replaced by its sent version with a new id.
  void _simulateUpload(int chatId, Json pending, {bool last = true}) {
    Json? file;
    void find(dynamic v) {
      if (file != null) return;
      if (v is Map<String, dynamic>) {
        if (v['@type'] == 'file' && v.o('remote')?.b('is_uploading_active') == true) {
          file = v;
        } else {
          v.values.forEach(find);
        }
      } else if (v is List) {
        v.forEach(find);
      }
    }

    find(pending['content']);
    final f = file;
    if (f == null) return;
    const steps = 6;
    for (var i = 1; i <= steps; i++) {
      Timer(Duration(milliseconds: 450 * i), () {
        final list = _messages[chatId] ?? const <Json>[];
        final index = list.indexWhere((m) => m.i('id') == pending.i('id'));
        if (index < 0) return; // cancelled
        final done = i == steps;
        (f['remote'] as Json)
          ..['uploaded_size'] = f.i('size') * i ~/ steps
          ..['is_uploading_active'] = !done
          ..['is_uploading_completed'] = done;
        client.emit({'@type': 'updateFile', 'file': Json.of(f)});
        if (!done) return;
        final sent = Json.of(pending)
          ..remove('sending_state')
          ..['id'] = _nextId += 1 << 20;
        list[index] = sent;
        client.emit({'@type': 'updateMessageSendSucceeded', 'message': sent, 'old_message_id': pending.i('id')});
        if (last) client.emit({'@type': 'updateChatLastMessage', 'chat_id': chatId, 'last_message': sent, 'positions': const <dynamic>[]});
      });
    }
  }

  Json _user(int id, String first, String last, {String? username, String status = 'userStatusOffline', bool bot = false}) => {
    '@type': 'user',
    'id': id,
    'first_name': first,
    'last_name': last,
    'usernames': username == null
        ? null
        : {
            '@type': 'usernames',
            'active_usernames': [username],
          },
    'phone_number': id == _me ? '8613800000000' : '',
    'status': {'@type': status, 'was_online': _now - 3600, 'expires': _now + 300},
    'type': {'@type': bot ? 'userTypeBot' : 'userTypeRegular'},
    'verification_status': {'@type': 'verificationStatus', 'is_verified': bot},
  };

  // ---- sticker sets ----

  Json _demoSticker(int setId, String emoji) => {
    '@type': 'sticker',
    'id': '${setId * 100 + _fileId}',
    'set_id': '$setId',
    'width': 512,
    'height': 512,
    'emoji': emoji,
    'format': {'@type': 'stickerFormatWebp'},
    'sticker': _file(20000),
  };

  Json _demoStickerSet(int id, String title, String name, List<String> emojis, {required bool installed}) => {
    '@type': 'stickerSet',
    'id': '$id',
    'title': title,
    'name': name,
    'is_installed': installed,
    'is_archived': false,
    'is_official': false,
    'sticker_type': {'@type': 'stickerTypeRegular'},
    'stickers': [for (final e in emojis) _demoSticker(id, e)],
  };

  late final List<Json> _stickerSets = [
    _demoStickerSet(9001, '徒步小熊', 'HikingBear', ['🥳', '😴', '🥾', '⛰️', '🔥', '👍', '😂', '🙏'], installed: true),
    _demoStickerSet(9002, 'Office Cat', 'OfficeCat', ['😺', '😹', '🙀', '😾', '☕', '💻', '📎'], installed: true),
    _demoStickerSet(9003, 'Pixel Fox', 'PixelFox', ['🦊', '😎', '😭', '🎉', '❤️', '👍'], installed: false),
    _demoStickerSet(9004, '周末青蛙', 'WeekendFrog', ['🐸', '😂', '🍺', '🛌', '🎮'], installed: false),
  ];
  final List<Json> _favoriteStickers = [];

  Json _stickerSetInfo(Json set) =>
      {...set, '@type': 'stickerSetInfo', 'size': set.l('stickers').length, 'covers': set.l('stickers').take(3).toList()}..remove('stickers');

  Json _stickerSetList(Iterable<Json> sets) {
    final infos = [for (final s in sets) _stickerSetInfo(s)];
    return {'@type': 'stickerSets', 'total_count': infos.length, 'sets': infos};
  }

  bool _stickerSetMatches(Json set, String query) {
    final q = query.toLowerCase();
    return set.s('title').toLowerCase().contains(q) || set.s('name').toLowerCase().contains(q);
  }

  Json? _stickerById(int fileId) {
    for (final set in _stickerSets) {
      for (final st in set.l('stickers')) {
        if (st.o('sticker')?.i('id') == fileId) return st;
      }
    }
    return null;
  }

  Json _message(int chatId, int sender, Json content, {int ago = 0, bool out = false, bool channel = false, Json extra = const {}}) {
    final id = _nextId += 1 << 20;
    return {
      '@type': 'message',
      'id': id,
      'chat_id': chatId,
      'sender_id': channel ? {'@type': 'messageSenderChat', 'chat_id': chatId} : {'@type': 'messageSenderUser', 'user_id': out ? _me : sender},
      'is_outgoing': out,
      'is_channel_post': channel,
      'date': _now - ago,
      'edit_date': 0,
      'media_album_id': '0',
      'content': content,
      ...extra,
    };
  }

  Json _msgText(String text, [List<Json> entities = const []]) => {'@type': 'messageText', 'text': _text(text, entities)};

  void _addChat(
    int id,
    String title,
    Json type,
    List<Json> oldestFirst, {
    int unread = 0,
    bool pinned = false,
    int order = 0,
    bool muted = false,
    int mentions = 0,
    List<int> folders = const [],
  }) {
    final messages = oldestFirst.reversed.toList();
    _messages[id] = messages;
    final readUpTo = unread >= messages.length ? 0 : messages[unread].i('id');
    final o = order == 0 ? (messages.isEmpty ? 1 : messages.first.i('date')) : order;
    _chats[id] = {
      '@type': 'chat',
      'id': id,
      'type': type,
      'title': title,
      'permissions': {
        '@type': 'chatPermissions',
        for (final k in const [
          'can_send_basic_messages',
          'can_send_photos',
          'can_send_videos',
          'can_send_documents',
          'can_send_audios',
          'can_send_voice_notes',
          'can_send_video_notes',
          'can_send_other_messages',
          'can_send_polls',
          'can_add_link_previews',
          'can_react_to_messages',
          'can_invite_users',
        ])
          k: true,
        'can_pin_messages': false,
        'can_change_info': false,
      },
      'last_message': messages.isEmpty ? null : messages.first,
      'positions': [
        {
          '@type': 'chatPosition',
          'list': {'@type': 'chatListMain'},
          'order': '${pinned ? o + 2000000000 : o}',
          'is_pinned': pinned,
        },
        for (final f in folders)
          {
            '@type': 'chatPosition',
            'list': {'@type': 'chatListFolder', 'chat_folder_id': f},
            'order': '$o',
            'is_pinned': false,
          },
      ],
      'unread_count': unread,
      'unread_mention_count': mentions,
      'last_read_inbox_message_id': readUpTo,
      'last_read_outbox_message_id': messages.length > 2 ? messages[2].i('id') : 0,
      'notification_settings': {'@type': 'chatNotificationSettings', 'use_default_mute_for': false, 'mute_for': muted ? 99999999 : 0},
      'is_marked_as_unread': false,
    };
  }

  void seed() {
    void emit(Json u) => client.emit(u);

    emit({
      '@type': 'updateOption',
      'name': 'my_id',
      'value': {'@type': 'optionValueInteger', 'value': '$_me'},
    });
    for (final u in [
      if (announceMe) _meUser,
      _user(2, '林', '晓彤', username: 'xiaotong', status: 'userStatusOnline')
        ..['phone_number'] = '8613900001111'
        ..['profile_photo'] = {
          '@type': 'profilePhoto',
          'id': '2',
          'small': _file(4000)..['remote'] = {'@type': 'remoteFile', 'id': 'AQADBQADq6cxG5YV8Uly'},
        }
        ..['emoji_status'] = _emojiStatus(DemoEmoji.heart),
      _user(3, 'Alex', 'Chen', status: 'userStatusRecently')..['emoji_status'] = _emojiStatus(DemoEmoji.star),
      _user(4, '王', '磊'),
      _user(5, 'RSS', 'Bot', username: 'rss_bot', bot: true),
      _user(8, 'Spam Info', 'Bot', username: 'spambot', bot: true),
      // Telegram's GIF search bot.
      _user(9, 'GIF', 'Search', username: 'gif', bot: true)..['type'] = {'@type': 'userTypeBot', 'is_inline': true, 'inline_query_placeholder': '搜索 GIF'},
      // A bot with Mini Apps: its menu, its keyboard, its main app.
      _user(10, '咖啡小馆', '', username: 'coffee_shop_bot', bot: true)
        ..['type'] = {'@type': 'userTypeBot', 'has_main_web_app': true, 'can_be_added_to_attachment_menu': true},
      _user(6, '周', '敏'),
      // The payment provider of 咖啡小馆's invoices.
      _user(11, 'Stripe', 'TEST', username: 'stripe_test_bot', bot: true),
      // Not a contact yet: can be added by phone number or by username.
      _user(7, '陈', '思远', username: 'siyuan', status: 'userStatusLastWeek')..['phone_number'] = '8613700002222',
    ]) {
      u['is_contact'] = _contacts.contains(u.i('id'));
      if (u.i('id') != _me) _people[u.i('id')] = u;
      // A copy, as with real TDLib: every update is a freshly decoded object.
      emit({'@type': 'updateUser', 'user': u.i('id') == _me ? u : Map<String, dynamic>.from(u)});
    }
    emit({
      '@type': 'updateBasicGroup',
      'basic_group': {
        '@type': 'basicGroup',
        'id': 20,
        'member_count': 5,
        'status': {'@type': 'chatMemberStatusCreator'},
        'is_active': true,
      },
    });
    emit({
      '@type': 'updateSupergroup',
      'supergroup': {
        '@type': 'supergroup',
        'id': 30,
        'member_count': 128400,
        'is_channel': true,
        'status': {'@type': 'chatMemberStatusMember'},
        'usernames': {
          '@type': 'usernames',
          'active_usernames': ['tech_daily'],
        },
        'verification_status': {'@type': 'verificationStatus', 'is_verified': true},
      },
    });
    emit({
      '@type': 'updateSupergroup',
      'supergroup': {
        '@type': 'supergroup',
        'id': 31,
        'member_count': 2360,
        'is_channel': false,
        'status': {
          '@type': 'chatMemberStatusAdministrator',
          'rights': {
            '@type': 'chatAdministratorRights',
            'can_change_info': true,
            'can_invite_users': true,
            'can_restrict_members': true,
            'can_delete_messages': true,
            'can_pin_messages': true,
            'can_manage_video_chats': true,
          },
        },
      },
    });
    // 科技日报's discussion group: not joined, but anyone may comment.
    emit({
      '@type': 'updateSupergroup',
      'supergroup': {
        '@type': 'supergroup',
        'id': 34,
        'member_count': 860,
        'is_channel': false,
        'join_to_send_messages': false,
        'status': {'@type': 'chatMemberStatusLeft'},
      },
    });
    emit({
      '@type': 'updateSupergroup',
      'supergroup': {
        '@type': 'supergroup',
        'id': 32,
        'member_count': 51200,
        'is_channel': true,
        // This account runs it: it may see its statistics.
        'status': {
          '@type': 'chatMemberStatusAdministrator',
          'rights': {
            '@type': 'chatAdministratorRights',
            'can_change_info': true,
            'can_post_messages': true,
            'can_edit_messages': true,
            'can_delete_messages': true,
            'can_invite_users': true,
          },
        },
      },
    });
    // A channel Telegram does not allow in iOS apps: CCGram shows the reason instead.
    emit({
      '@type': 'updateSupergroup',
      'supergroup': {
        '@type': 'supergroup',
        'id': 33,
        'member_count': 9300,
        'is_channel': true,
        'status': {'@type': 'chatMemberStatusMember'},
        'restriction_info': {
          '@type': 'restrictionInfo',
          'restriction_reason': 'This channel can’t be displayed because it was used to spread pornographic content.',
          'has_sensitive_content': true,
        },
      },
    });

    // --- private chat with every common message kind ---
    final p = <Json>[];
    Json add(Json m) {
      p.add(m);
      return m;
    }

    add(_message(1002, 2, {'@type': 'messageContactRegistered'}, ago: 90000));
    add(_message(1002, 2, _msgText('周末一起去爬山吗？天气预报说是晴天 ☀️'), ago: 86000));
    final asked = add(_message(1002, 2, _msgText('路线我看了两条，一条 8 公里比较平缓，另一条 12 公里但风景更好，沿途有瀑布。你更想走哪条？'), ago: 85900));
    add(
      _message(
        1002,
        2,
        _msgText('走 12 公里那条吧，难得出去一次'),
        ago: 85000,
        out: true,
        extra: {
          'reply_to': {'@type': 'messageReplyToMessage', 'chat_id': 1002, 'message_id': asked['id']},
        },
      ),
    );
    add(
      _message(1002, 2, {
        '@type': 'messagePhoto',
        'photo': {
          '@type': 'photo',
          'sizes': [
            {'@type': 'photoSize', 'type': 'x', 'photo': _photoFile(182000), 'width': 1280, 'height': 853},
          ],
        },
        'caption': _text('上次去拍的，就是这条线'),
      }, ago: 84000),
    );
    add(
      _message(
        1002,
        2,
        _msgText('格式测试：粗体、斜体、代码 flutter run、链接 https://flutter.dev 和 剧透内容。', [
          _entity(5, 2, 'textEntityTypeBold'),
          _entity(8, 2, 'textEntityTypeItalic'),
          _entity(14, 11, 'textEntityTypeCode'),
          _entity(29, 19, 'textEntityTypeUrl'),
          _entity(51, 4, 'textEntityTypeSpoiler'),
        ]),
        ago: 4000,
        out: true,
        extra: {'edit_date': _now - 3900},
      ),
    );
    add(
      _message(1002, 2, {
        '@type': 'messageDocument',
        'document': {'@type': 'document', 'file_name': '爬山装备清单.pdf', 'mime_type': 'application/pdf', 'document': _file(2480000)},
        'caption': _text(''),
      }, ago: 3800),
    );
    add(
      _message(1002, 2, {
        '@type': 'messageVoiceNote',
        'voice_note': {'@type': 'voiceNote', 'duration': 17, 'mime_type': 'audio/ogg', 'voice': _file(42000)},
        'caption': _text(''),
      }, ago: 3700),
    );
    add(
      _message(1002, 2, {
        '@type': 'messageVideo',
        'video': {'@type': 'video', 'duration': 94, 'width': 1920, 'height': 1080, 'file_name': 'trail.mp4', 'video': _videoFile(18400000)},
        'caption': _text('沿途的瀑布，比照片里看着还壮观'),
      }, ago: 3600),
    );
    add(
      _message(1002, 2, {
        '@type': 'messagePhoto',
        'photo': {
          '@type': 'photo',
          'sizes': [
            {'@type': 'photoSize', 'type': 'x', 'photo': _photoFile(204000), 'width': 1600, 'height': 1000},
          ],
        },
        'caption': _text('山顶看到的晚霞，比天气预报说的还要好。路线和停车的地方都整理在这里了：https://example.com/sunset-trail', [_entity(35, 32, 'textEntityTypeUrl')]),
      }, ago: 3590),
    );
    if (kDemoWebm.isNotEmpty) {
      add(
        _message(1002, 2, {
          '@type': 'messageSticker',
          'sticker': {
            '@type': 'sticker',
            'set_id': '0',
            'width': 512,
            'height': 512,
            'emoji': '🎬',
            'format': {'@type': 'stickerFormatWebm'},
            'sticker': _localFile(kDemoWebm, 200000),
          },
        }, ago: 3560),
      );
    }
    if (kDemoGif.isNotEmpty) {
      add(
        _message(1002, 2, {
          '@type': 'messageAnimation',
          'animation': {'@type': 'animation', 'duration': 3, 'width': 640, 'height': 360, 'mime_type': 'video/mp4', 'animation': _localFile(kDemoGif, 900000)},
          'caption': _text(''),
        }, ago: 3550),
      );
    }
    add(
      _message(1002, 2, {
        '@type': 'messagePoll',
        'poll': {
          '@type': 'poll',
          'question': _text('几点出发？'),
          'options': [
            {'@type': 'pollOption', 'text': _text('早上 7 点'), 'voter_count': 1, 'vote_percentage': 33, 'is_chosen': false},
            {'@type': 'pollOption', 'text': _text('早上 8 点'), 'voter_count': 2, 'vote_percentage': 67, 'is_chosen': true},
          ],
          'total_voter_count': 3,
          'is_anonymous': false,
          'type': {'@type': 'pollTypeRegular'},
          'is_closed': false,
        },
      }, ago: 3500),
    );
    add(
      _message(1002, 2, {
        '@type': 'messageLocation',
        'location': {'@type': 'location', 'latitude': 30.2741, 'longitude': 120.1551},
      }, ago: 3400),
    );
    add(
      _message(
        1002,
        2,
        {
          '@type': 'messageCall',
          'is_video': false,
          'discard_reason': {'@type': 'callDiscardReasonHungUp'},
          'duration': 185,
        },
        ago: 3300,
        out: true,
      ),
    );
    add(
      _message(1002, 2, {
        '@type': 'messageSticker',
        'sticker': {
          '@type': 'sticker',
          'set_id': '9001',
          'width': 512,
          'height': 512,
          'emoji': '🥳',
          'format': {'@type': 'stickerFormatWebp'},
          'sticker': _file(30000),
        },
      }, ago: 3200),
    );
    add(
      _message(
        1002,
        2,
        _msgText('文章不错，推荐给你 https://example.com/hiking-guide'),
        ago: 3000,
        extra: {
          'forward_info': {
            '@type': 'messageForwardInfo',
            'origin': {'@type': 'messageOriginChannel', 'chat_id': -1030},
            'date': _now - 9000,
          },
          'interaction_info': {
            '@type': 'messageInteractionInfo',
            'reactions': {
              '@type': 'messageReactions',
              'reactions': [
                {
                  '@type': 'messageReaction',
                  'type': {'@type': 'reactionTypeEmoji', 'emoji': '👍'},
                  'total_count': 2,
                  'is_chosen': true,
                },
                {
                  '@type': 'messageReaction',
                  'type': {'@type': 'reactionTypeEmoji', 'emoji': '🔥'},
                  'total_count': 1,
                  'is_chosen': false,
                },
              ],
            },
          },
        },
      ),
    );
    (p.last['content'] as Json)['link_preview'] = {
      '@type': 'linkPreview',
      'url': 'https://example.com/hiking-guide',
      'site_name': 'Example',
      'title': '新手徒步完全指南',
      'description': _text('从装备、路线规划到补给和安全，一篇讲清楚第一次徒步需要知道的事。'),
      'type': {'@type': 'linkPreviewTypeArticle'},
    };
    add(_message(1002, 2, _msgText('好的，那就这么定了 👌'), ago: 600, out: true));
    add(_message(1002, 2, _msgText('对了，周五晚上有个促销活动，登山杖打折，要不要一起看看？'), ago: 300));
    add(_message(1002, 2, _msgText('记得带够水，至少 2 升'), ago: 120));
    add(
      _message(
        1002,
        2,
        _msgText('这条发送失败的消息'),
        ago: 60,
        out: true,
        extra: {
          'sending_state': {
            '@type': 'messageSendingStateFailed',
            'error': {'@type': 'error', 'code': 400, 'message': 'demo'},
            'can_retry': true,
          },
        },
      ),
    );
    // Self-destructs 10 s after it is opened; the demo burns it a few seconds after
    // the chat is read, as if it had been opened on another device.
    add(
      _message(
        1002,
        2,
        {
          '@type': 'messagePhoto',
          'photo': {
            '@type': 'photo',
            'sizes': [
              {'@type': 'photoSize', 'type': 'x', 'photo': _photoFile(176000), 'width': 1280, 'height': 960},
            ],
          },
          'caption': _text(''),
          'is_secret': true,
        },
        ago: 30,
        extra: {
          'self_destruct_type': {'@type': 'messageSelfDestructTypeTimer', 'self_destruct_time': 10},
        },
      ),
    );
    _addChat(1002, '林 晓彤', {'@type': 'chatTypePrivate', 'user_id': 2}, p, unread: 0, pinned: true, folders: [1]);

    // --- group ---
    final g = <Json>[
      _message(-20, 3, {
        '@type': 'messageBasicGroupChatCreate',
        'title': '周末徒步小队',
        'member_user_ids': [1, 2, 3, 4],
      }, ago: 200000),
      _message(-20, 3, _msgText('大家周六的车我来订，7 座商务车够吗？'), ago: 7200),
      _message(-20, 4, _msgText('够了，我们一共 5 个人'), ago: 7100),
      _message(-20, 4, _msgText('我带相机，到时候给大家拍照 📷'), ago: 7050),
      _message(-20, 2, _msgText('需要我准备午餐吗？可以做点三明治'), ago: 7000),
      _message(-20, 1, _msgText('太好了，我带水果和能量棒'), ago: 6900, out: true),
      _message(-20, 6, {
        '@type': 'messageChatAddMembers',
        'member_user_ids': [6],
      }, ago: 6000),
      _message(-20, 6, _msgText('大家好，我是周敏，第一次参加，请多关照'), ago: 5900),
      for (var i = 0; i < 3; i++)
        _message(
          -20,
          4,
          {
            '@type': 'messagePhoto',
            'photo': {
              '@type': 'photo',
              'sizes': [
                {'@type': 'photoSize', 'type': 'x', 'photo': _photoFile(150000), 'width': 1280, 'height': 960},
              ],
            },
            'caption': _text(i == 0 ? '上次踩点拍的三张，路况很好' : ''),
          },
          ago: 5000,
          extra: {'media_album_id': '777'},
        ),
      _message(
        -20,
        3,
        _msgText('周六 7:40 小区东门集合，车牌尾号 5A7。邀请链接：https://t.me/+DemoInviteHash', [_entity(29, 28, 'textEntityTypeUrl')]),
        ago: 4800,
        extra: {'is_pinned': true},
      ),
      _message(-20, 3, _msgText('@ccgram_demo 你那边能再确认一下集合地点吗？', [_entity(0, 12, 'textEntityTypeMention')]), ago: 500, extra: {'contains_unread_mention': true}),
      _message(-20, 4, _msgText('集合时间改到 7:40，司机说 8 点后高速容易堵'), ago: 400),
      _message(-20, 2, _msgText('收到 👍'), ago: 380),
    ];
    _addChat(-20, '周末徒步小队', {'@type': 'chatTypeBasicGroup', 'basic_group_id': 20}, g, unread: 3, mentions: 1, folders: [1]);
    // Its admins restricted saving content: copying, saving and forwarding (as a copy) still work.
    _chats[-20]!['has_protected_content'] = true;

    // --- channels ---
    Json views(int n) => {
      'interaction_info': {'@type': 'messageInteractionInfo', 'view_count': n},
    };
    // Comments: a channel post's reply_info counts them; they live in the discussion group.
    Json replies(int count, List<int> users) => {
      '@type': 'messageReplyInfo',
      'reply_count': count,
      'recent_replier_ids': [
        for (final u in users) {'@type': 'messageSenderUser', 'user_id': u},
      ],
      'last_read_inbox_message_id': 0,
      'last_read_outbox_message_id': 0,
      'last_message_id': 0,
    };
    final flutterPost = _message(
      -1030,
      0,
      _msgText(
        'Flutter 发布新的稳定版，Impeller 渲染引擎在 iOS 上的帧率稳定性进一步提升，同时带来了更快的热重载和更小的包体积。\n\n本次更新重点：\n• 渲染：减少首帧卡顿\n• 工具：DevTools 新增内存视图\n• 生态：Swift Package Manager 成为默认集成方式',
      ),
      ago: 30000,
      channel: true,
      extra: {
        'interaction_info': {
          '@type': 'messageInteractionInfo',
          'view_count': 48200,
          'reply_info': replies(3, [2, 4, 3]),
        },
      },
    );
    final applePost = _message(
      -1030,
      0,
      _msgText('苹果公布秋季发布会日期，预计会更新 iPhone 与 Apple Watch 产品线。'),
      ago: 9000,
      channel: true,
      extra: {
        'interaction_info': {'@type': 'messageInteractionInfo', 'view_count': 31900, 'reply_info': replies(0, [])},
      },
    );
    _addChat(
      -1030,
      '科技日报',
      {'@type': 'chatTypeSupergroup', 'supergroup_id': 30, 'is_channel': true},
      [flutterPost, applePost, _message(-1030, 0, _msgText('#推广 今日促销：多款开发者工具限时五折，活动持续到周日。'), ago: 1800, channel: true, extra: views(8700))],
      unread: 2,
      muted: true,
      folders: [2],
    );
    // Its discussion group, not joined: each post has a copy there that the comments answer.
    Json copyOf(Json post, int count, List<int> users) => _message(
      -1034,
      0,
      post.o('content')!,
      ago: _now - post.i('date') - 2,
      extra: {
        'sender_id': {'@type': 'messageSenderChat', 'chat_id': -1030},
        'forward_info': {
          '@type': 'messageForwardInfo',
          'origin': {'@type': 'messageOriginChannel', 'chat_id': -1030, 'message_id': post.i('id'), 'author_signature': ''},
          'date': post.i('date'),
        },
        'interaction_info': {'@type': 'messageInteractionInfo', 'view_count': 0, 'reply_info': replies(count, users)},
      },
    );
    final flutterCopy = copyOf(flutterPost, 3, [2, 4, 3]);
    Json thread(int starter) => {
      'topic_id': {'@type': 'messageTopicThread', 'message_thread_id': starter},
      'reply_to': {'@type': 'messageReplyToMessage', 'chat_id': -1034, 'message_id': starter},
    };
    final hotReload = _message(-1034, 3, _msgText('热重载快了很多，大项目上能明显感觉到'), ago: 29000, extra: thread(flutterCopy.i('id')));
    final oldPhones = _message(-1034, 4, _msgText('Impeller 在老机型上表现怎么样？'), ago: 28000, extra: thread(flutterCopy.i('id')));
    final agreed = _message(
      -1034,
      2,
      _msgText('同感，改个颜色基本一秒就出来了'),
      ago: 27000,
      extra: {
        ...thread(flutterCopy.i('id')),
        'reply_to': {'@type': 'messageReplyToMessage', 'chat_id': -1034, 'message_id': hotReload.i('id')},
      },
    );
    // Created after them, as its post is newer: ids follow time.
    final appleCopy = copyOf(applePost, 0, []);
    _addChat(
      -1034,
      '科技日报 评论区',
      {'@type': 'chatTypeSupergroup', 'supergroup_id': 34, 'is_channel': false},
      [flutterCopy, hotReload, oldPhones, agreed, appleCopy],
    );
    // Not in any chat list: reached only through the comments.
    _chats[-1034]!['positions'] = <Json>[];
    _threads[flutterPost.i('id')] = (-1034, flutterCopy.i('id'));
    _threads[applePost.i('id')] = (-1034, appleCopy.i('id'));
    _addChat(
      -1032,
      '每日一图',
      {'@type': 'chatTypeSupergroup', 'supergroup_id': 32, 'is_channel': true},
      [
        _message(
          -1032,
          0,
          {
            '@type': 'messagePhoto',
            'photo': {
              '@type': 'photo',
              'sizes': [
                {'@type': 'photoSize', 'type': 'x', 'photo': _photoFile(240000), 'width': 1200, 'height': 1500},
              ],
            },
            'caption': _text('清晨的山谷，雾气还没有散去。'),
          },
          ago: 5000,
          channel: true,
          extra: views(12800),
        ),
        // Marked 18+ by Telegram: covered until asked for.
        _message(
          -1032,
          0,
          {
            '@type': 'messagePhoto',
            'photo': {
              '@type': 'photo',
              'sizes': [
                {'@type': 'photoSize', 'type': 'x', 'photo': _photoFile(180000), 'width': 1200, 'height': 900},
              ],
            },
            'caption': _text('夜色。'),
          },
          ago: 4000,
          channel: true,
          extra: {
            ...views(9100),
            'restriction_info': {'@type': 'restrictionInfo', 'restriction_reason': '', 'has_sensitive_content': true},
          },
        ),
      ],
      unread: 1,
      folders: [2],
    );
    _addChat(
      -1033,
      '深夜频道',
      {'@type': 'chatTypeSupergroup', 'supergroup_id': 33, 'is_channel': true},
      [_message(-1033, 0, _msgText('今晚的内容已更新。'), ago: 7000, channel: true, extra: views(5200))],
      unread: 0,
      muted: true,
      folders: [2],
    );
    _addChat(
      -1031,
      'Flutter 中文交流群',
      {'@type': 'chatTypeSupergroup', 'supergroup_id': 31, 'is_channel': false},
      [
        _message(-1031, 3, _msgText('有人遇到过 iOS 上 TextField 被键盘遮挡的问题吗？'), ago: 15000),
        _message(-1031, 4, _msgText('用 Scaffold 的 resizeToAvoidBottomInset 就行，默认是开的'), ago: 14000),
      ],
      unread: 0,
      muted: true,
      order: _now - 14000,
    );
    _chats[-1031]!['pending_join_requests'] = _pendingJoin();
    // A voice chat going on in it.
    _chats[-1031]!['video_chat'] = _groupCalls.seed(_now);
    _addChat(
      1005,
      'RSS Bot',
      {'@type': 'chatTypePrivate', 'user_id': 5},
      [
        _message(
          1005,
          5,
          _msgText('你订阅的 3 个源有更新，点击下面的按钮查看。'),
          ago: 40000,
          extra: {
            'reply_markup': {
              '@type': 'replyMarkupInlineKeyboard',
              'rows': [
                [
                  {
                    '@type': 'inlineKeyboardButton',
                    'text': '查看更新',
                    'type': {'@type': 'inlineKeyboardButtonTypeCallback', 'data': 'YQ=='},
                  },
                  {
                    '@type': 'inlineKeyboardButton',
                    'text': '打开网站',
                    'type': {'@type': 'inlineKeyboardButtonTypeUrl', 'url': 'https://example.com'},
                  },
                ],
              ],
            },
          },
        ),
        // Less common kinds of message, to see how each one looks.
        _message(
          1005,
          5,
          {
            '@type': 'messageGame',
            'game': {'@type': 'game', 'id': '1', 'short_name': 'demo_game', 'title': '跳一跳', 'text': _text(''), 'description': '按住屏幕蓄力，松开起跳，看你能跳多远。'},
          },
          ago: 30000,
          extra: {
            'reply_markup': {
              '@type': 'replyMarkupInlineKeyboard',
              'rows': [
                [
                  {
                    '@type': 'inlineKeyboardButton',
                    'text': '开始游戏',
                    'type': {'@type': 'inlineKeyboardButtonTypeCallbackGame'},
                  },
                ],
              ],
            },
          },
        ),
        _message(
          1005,
          5,
          {
            '@type': 'messageInvoice',
            'product_info': {'@type': 'productInfo', 'title': '专业版会员（1 个月）', 'description': _text('解锁无限订阅源和全文推送。')},
            'currency': 'USD',
            'total_amount': 499,
            'start_parameter': '',
            'is_test': true,
            'need_shipping_address': false,
            'receipt_message_id': '0',
          },
          ago: 29000,
          extra: {
            'reply_markup': {
              '@type': 'replyMarkupInlineKeyboard',
              'rows': [
                [
                  {
                    '@type': 'inlineKeyboardButton',
                    'text': '支付 \$4.99',
                    'type': {'@type': 'inlineKeyboardButtonTypeBuy'},
                  },
                ],
                [
                  {
                    '@type': 'inlineKeyboardButton',
                    'text': '复制优惠码',
                    'type': {'@type': 'inlineKeyboardButtonTypeCopyText', 'text': 'DEMO2026'},
                  },
                  {
                    '@type': 'inlineKeyboardButton',
                    'text': '联系客服',
                    'type': {'@type': 'inlineKeyboardButtonTypeUser', 'user_id': 3},
                  },
                ],
              ],
            },
          },
        ),
        _message(1005, 5, {
          '@type': 'messageChecklist',
          'list': {
            '@type': 'checklist',
            'title': _text('出发前检查'),
            'tasks': [
              {'@type': 'checklistTask', 'id': 1, 'text': _text('充电宝'), 'completion_date': _now - 3000},
              {'@type': 'checklistTask', 'id': 2, 'text': _text('雨衣'), 'completion_date': 0},
              {'@type': 'checklistTask', 'id': 3, 'text': _text('登山杖'), 'completion_date': 0},
            ],
            'can_mark_tasks_as_done': true,
          },
        }, ago: 28000),
        _message(1005, 5, {
          '@type': 'messageGiveaway',
          'parameters': {'@type': 'giveawayParameters', 'winners_selection_date': _now + 86400 * 3, 'only_new_members': true, 'prize_description': '另送定制贴纸一套'},
          'winner_count': 5,
          'prize': {'@type': 'giveawayPrizePremium', 'month_count': 3},
        }, ago: 27000),
        _message(1005, 5, {
          '@type': 'messagePaidMedia',
          'star_count': '25',
          'media': [
            {'@type': 'paidMediaPreview', 'width': 800, 'height': 600, 'duration': 0},
          ],
          'caption': _text('高清原图'),
        }, ago: 26000),
        _message(1005, 5, {
          '@type': 'messageRichMessage',
          'message': {
            '@type': 'richMessage',
            'blocks': [
              {
                '@type': 'pageBlockHeader',
                'header': {'@type': 'richTextPlain', 'text': '本周更新'},
              },
              {
                '@type': 'pageBlockParagraph',
                'text': {'@type': 'richTextPlain', 'text': '新增 12 个订阅源，修复了推送延迟的问题。'},
              },
            ],
          },
        }, ago: 25000),
        _message(1005, 5, {'@type': 'messageStory', 'story_poster_chat_id': 1005, 'story_id': 1, 'via_mention': false}, ago: 24000),
      ],
    );
    // Saved Messages: a post and a message saved from other chats, and a note.
    _addChat(
      1001,
      '我',
      {'@type': 'chatTypePrivate', 'user_id': _me},
      [
        _message(
          1001,
          1,
          _msgText('Flutter 新版本发布：渲染引擎全面换成 Impeller，启动速度提升 30%。'),
          ago: 400000,
          out: true,
          extra: {
            ..._savedIn(-1030),
            'forward_info': {
              '@type': 'messageForwardInfo',
              'origin': {'@type': 'messageOriginChannel', 'chat_id': -1030, 'message_id': 1 << 20, 'author_signature': ''},
              'date': _now - 401000,
            },
          },
        ),
        _message(
          1001,
          1,
          _msgText('周六 7:40 小区东门集合，记得带身份证'),
          ago: 300000,
          out: true,
          extra: {
            ..._savedIn(1002),
            'forward_info': {
              '@type': 'messageForwardInfo',
              'origin': {'@type': 'messageOriginUser', 'sender_user_id': 2},
              'date': _now - 301000,
            },
          },
        ),
        _message(1001, 1, _msgText('备忘：周五前把报销单交了'), ago: 170000, out: true, extra: _savedIn(_myNotes)),
      ],
    );
    _addChat(
      1003,
      'Alex Chen',
      {'@type': 'chatTypePrivate', 'user_id': 3},
      [
        _message(1003, 3, _msgText('The slides look great, thanks for the quick turnaround!'), ago: 50000),
        _message(1003, 3, _msgText('And congrats on the launch! 🎉'), ago: 49000, extra: {'effect_id': '6104'}),
      ],
      unread: 2,
    );

    // A secret chat, to try the self-destruct timer and the key comparison screen.
    emit({
      '@type': 'updateSecretChat',
      'secret_chat': {
        '@type': 'secretChat',
        'id': 77,
        'user_id': 2,
        'state': {'@type': 'secretChatStateReady'},
        'is_outbound': true,
        // 36 bytes, base64.
        'key_hash': 'G+TkG05OseSxG+ROTuQbsRux5E4b5E6x5BtO5LGx5E4b5OSxG04b',
        'layer': 144,
      },
    });
    _addChat(
      1500,
      '林 晓彤',
      {'@type': 'chatTypeSecret', 'secret_chat_id': 77, 'user_id': 2},
      [
        _message(1500, 2, _msgText('这里说话方便些'), ago: 4000),
        _message(1500, 1, _msgText('好，用这个聊'), ago: 3900, out: true),
        _message(
          1500,
          2,
          _msgText('密码是 7408，看完就会消失'),
          ago: 3800,
          extra: {
            'self_destruct_type': {'@type': 'messageSelfDestructTypeTimer', 'self_destruct_time': 15},
          },
        ),
      ],
      order: 5,
    );

    _addChat(
      1010,
      '咖啡小馆',
      {'@type': 'chatTypePrivate', 'user_id': 10},
      [
        _message(
          1010,
          10,
          _msgText('欢迎光临咖啡小馆 ☕ 点下面的按钮看菜单，也可以用下方的键盘。'),
          ago: 52000,
          extra: {
            'reply_markup': {
              '@type': 'replyMarkupInlineKeyboard',
              'rows': [
                [
                  {
                    '@type': 'inlineKeyboardButton',
                    'text': '☕ 打开菜单',
                    'type': {'@type': 'inlineKeyboardButtonTypeWebApp', 'url': 'https://coffee.demo/menu'},
                  },
                ],
              ],
            },
          },
        ),
        // Coffee beans, paid by card (a test invoice: Stripe's test mode).
        _message(
          1010,
          10,
          {
            '@type': 'messageInvoice',
            'product_info': {'@type': 'productInfo', 'title': '咖啡豆 · 耶加雪菲 250g', 'description': _text('浅烘，花香和柑橘味。下单后 2 天内发货。')},
            'currency': 'CNY',
            'total_amount': 8800,
            'start_parameter': 'beans',
            'is_test': true,
            'need_shipping_address': true,
            'receipt_message_id': 0,
          },
          ago: 51500,
          extra: {
            'reply_markup': {
              '@type': 'replyMarkupInlineKeyboard',
              'rows': [
                [
                  {
                    '@type': 'inlineKeyboardButton',
                    'text': '支付 ¥88.00',
                    'type': {'@type': 'inlineKeyboardButtonTypeBuy'},
                  },
                ],
              ],
            },
          },
        ),
        _message(1010, 10, _msgText('今天推荐燕麦拿铁。'), ago: 51000, extra: {'reply_markup': _coffeeKeyboard}),
      ],
      order: 6,
    );
    _chats[1010]!['reply_markup_message_id'] = _messages[1010]!.first.i('id');
    emit({
      '@type': 'updateAttachmentMenuBots',
      'bots': [
        {
          '@type': 'attachmentMenuBot',
          'bot_user_id': 10,
          'supports_self_chat': true,
          'supports_user_chats': true,
          'supports_bot_chats': false,
          'supports_group_chats': true,
          'supports_channel_chats': false,
          'request_write_access': false,
          'is_added': true,
          'show_in_attachment_menu': true,
          'show_in_side_menu': false,
          'name': '咖啡小馆',
        },
      ],
    });

    _seedForum(emit);
    emit(_more.themesUpdate());
    // Alex Chen's chat has a theme both see.
    _chats[1003]?['theme'] = {'@type': 'chatThemeEmoji', 'name': '⛄'};
    emit({
      '@type': 'updateAvailableMessageEffects',
      'reaction_effect_ids': [
        for (final e in DemoEmoji.effects.entries)
          if (!e.value.$2) '${e.key}',
      ],
      'sticker_effect_ids': [
        for (final e in DemoEmoji.effects.entries)
          if (e.value.$2) '${e.key}',
      ],
    });

    for (final c in _chats.values) {
      final kind = c.o('type')?.type;
      c['can_be_reported'] = kind == 'chatTypeBasicGroup' || kind == 'chatTypeSupergroup';
      emit({'@type': 'updateNewChat', 'chat': c});
    }
    emit(_foldersUpdate());
    emit({
      '@type': 'updateUnreadChatCount',
      'chat_list': {'@type': 'chatListMain'},
      'unread_count': 4,
    });
    emit({
      '@type': 'updateUnreadChatCount',
      'chat_list': {'@type': 'chatListFolder', 'chat_folder_id': 1},
      'unread_count': 1,
    });
    emit({
      '@type': 'updateUnreadChatCount',
      'chat_list': {'@type': 'chatListFolder', 'chat_folder_id': 2},
      'unread_count': 2,
    });
    emit({
      '@type': 'updateConnectionState',
      'state': {'@type': 'connectionStateReady'},
    });
    if (reviewSignIn) {
      _waitForReviewCode();
      return;
    }
    if (kDemoAuthStep == 'password') {
      emit({
        '@type': 'updateAuthorizationState',
        'authorization_state': {'@type': 'authorizationStateWaitPassword', 'password_hint': '演示密码是 Demo-123'},
      });
      return;
    }
    emit({
      '@type': 'updateAuthorizationState',
      'authorization_state': {'@type': 'authorizationStateReady'},
    });
  }

  FutureOr<Json> _handle(String type, Json params) {
    // Requests that tell other people something about the user are logged in debug
    // runs, to check what the app does and does not send.
    if (kDebugMode && _tellTales.contains(type) && (type != 'setOption' || params.s('name') == 'online')) {
      debugPrint('[demo] $type${type == 'setOption' ? ' online=${params.o('value')?.b('value')}' : ''}');
    }
    const ok = <String, dynamic>{'@type': 'ok'};
    final chatId = params.i('chat_id');
    if (DemoBusiness.handled.contains(type)) return _business.handle(type, params, premium: _meUser.b('is_premium'));
    if (DemoMore.handled.contains(type)) return _more.handle(type, params, premium: _meUser.b('is_premium'));
    if (DemoGroupCalls.handled.contains(type)) {
      return _groupCalls.handle(type, params, (chat, id) {
        _chats[chat]?['video_chat'] = {'@type': 'videoChat', 'group_call_id': id, 'has_participants': id != 0};
        Timer.run(() => client.emit({'@type': 'updateChatVideoChat', 'chat_id': chat, 'video_chat': _chats[chat]?['video_chat']}));
      });
    }
    switch (type) {
      case 'checkAuthenticationCode':
        if (params.s('code') != ReviewAccount.code) throw TdError(400, 'PHONE_CODE_INVALID');
        Timer.run(
          () => client.emit({
            '@type': 'updateAuthorizationState',
            'authorization_state': {'@type': 'authorizationStateReady'},
          }),
        );
        return ok;
      case 'setAuthenticationPhoneNumber':
        if (!ReviewAccount.matches(params.s('phone_number'))) throw TdError(400, 'PHONE_NUMBER_INVALID');
        Timer.run(_waitForReviewCode);
        return ok;
      // Signing out of the review account: it closes, and the app goes back to a
      // real sign-in. (A demo build has nothing to go back to.)
      case 'logOut' when !kDemoMode:
        Timer.run(() {
          for (final kind in ['authorizationStateLoggingOut', 'authorizationStateClosed']) {
            client.emit({
              '@type': 'updateAuthorizationState',
              'authorization_state': {'@type': kind},
            });
          }
        });
        return ok;
      case 'checkAuthenticationPassword':
        if (params.s('password') != 'Demo-123') throw TdError(400, 'PASSWORD_HASH_INVALID');
        Timer.run(
          () => client.emit({
            '@type': 'updateAuthorizationState',
            'authorization_state': {'@type': 'authorizationStateReady'},
          }),
        );
        return ok;
      case 'setName':
        _meUser['first_name'] = params.s('first_name');
        _meUser['last_name'] = params.s('last_name');
        _emitMe();
        return ok;
      case 'setBio':
        _bio = params.s('bio');
        return ok;
      case 'checkChatUsername':
        return {'@type': params.s('username').toLowerCase() == 'telegram' ? 'checkChatUsernameResultUsernameOccupied' : 'checkChatUsernameResultOk'};
      case 'setUsername':
        final name = params.s('username');
        _meUser['usernames'] = name.isEmpty
            ? null
            : {
                '@type': 'usernames',
                'active_usernames': [name],
              };
        _emitMe();
        return ok;
      case 'setProfilePhoto':
      case 'deleteProfilePhoto':
        return ok;
      case 'sendPhoneNumberCode':
      case 'resendPhoneNumberCode':
        if (type == 'sendPhoneNumberCode') _pendingPhone = params.s('phone_number');
        return {
          '@type': 'authenticationCodeInfo',
          'phone_number': _pendingPhone,
          'type': {'@type': 'authenticationCodeTypeSms', 'length': 5},
          'timeout': 60,
        };
      case 'checkPhoneNumberCode':
        if (params.s('code') != '12345') throw TdError(400, 'PHONE_CODE_INVALID');
        _meUser['phone_number'] = _pendingPhone.replaceAll('+', '');
        _emitMe();
        return ok;
      case 'getActiveSessions':
        return {
          '@type': 'sessions',
          'sessions': [for (final s in _sessions) Map<String, dynamic>.from(s)],
          'inactive_session_ttl_days': _ttlDays,
        };
      case 'terminateSession':
        _sessions.removeWhere((s) => '${s['id']}' == '${params['session_id']}');
        return ok;
      case 'terminateAllOtherSessions':
        _sessions.removeWhere((s) => !s.b('is_current'));
        return ok;
      case 'confirmSession':
        for (final s in _sessions) {
          if ('${s['id']}' == '${params['session_id']}') s['is_unconfirmed'] = false;
        }
        return ok;
      case 'setInactiveSessionTtl':
        _ttlDays = params.i('inactive_session_ttl_days');
        return ok;
      case 'getPasswordState':
        return _passwordState();
      case 'getRecoveryEmailAddress':
        _checkDemoPassword(params.s('password'));
        return {'@type': 'recoveryEmailAddress', 'recovery_email_address': _recoveryEmail};
      case 'setPassword':
        _checkDemoPassword(params.s('old_password'));
        final email = params.b('set_recovery_email_address') ? params.s('new_recovery_email_address') : '';
        if (email.isNotEmpty) {
          if (!email.contains('@')) throw TdError(400, 'EMAIL_INVALID');
          // Like Telegram: nothing changes until the recovery email is confirmed.
          _pendingRecovery = (email: email, password: params.s('new_password'), hint: params.s('new_hint'));
        } else {
          _password = params.s('new_password');
          _passwordHint = params.s('new_hint');
          if (_password.isEmpty) _recoveryEmail = '';
        }
        return _passwordState();
      case 'setRecoveryEmailAddress':
        _checkDemoPassword(params.s('password'));
        if (!params.s('new_recovery_email_address').contains('@')) throw TdError(400, 'EMAIL_INVALID');
        _pendingRecovery = (email: params.s('new_recovery_email_address'), password: null, hint: '');
        return _passwordState();
      case 'checkRecoveryEmailAddressCode':
        final pending = _pendingRecovery;
        if (pending == null || params.s('code') != '123456') throw TdError(400, 'CODE_INVALID');
        _recoveryEmail = pending.email;
        if (pending.password != null) {
          _password = pending.password!;
          _passwordHint = pending.hint;
        }
        _pendingRecovery = null;
        return _passwordState();
      case 'cancelRecoveryEmailAddressVerification':
        _pendingRecovery = null;
        return _passwordState();
      case 'resendRecoveryEmailAddressCode':
        return _passwordState();
      case 'getChatPinnedMessage':
        return (_messages[chatId] ?? const <Json>[]).firstWhere((m) => m.b('is_pinned'), orElse: () => throw TdError(404, 'Not found'));
      case 'checkChatInviteLink':
        return {
          '@type': 'chatInviteLinkInfo',
          'chat_id': 0,
          'accessible_for': 0,
          'type': {'@type': 'inviteLinkChatTypeSupergroup'},
          'title': '周末徒步 · 大群',
          'description': '每周发布活动，欢迎新朋友。',
          'member_count': 1280,
          'creates_join_request': true,
        };
      case 'joinChatByInviteLink':
        return {'@type': 'chatJoinResultRequestSent'};
      case 'getUserPrivacySettingRules':
        return {
          '@type': 'userPrivacySettingRules',
          'rules':
              _privacyRules[params.o('setting')?.type] ??
              [
                {'@type': 'userPrivacySettingRuleAllowAll'},
              ],
        };
      case 'setUserPrivacySettingRules':
        _privacyRules[params.o('setting')?.type ?? ''] = params.o('rules')?.l('rules') ?? [];
        return ok;
      case 'getBlockedMessageSenders':
        return {
          '@type': 'messageSenders',
          'total_count': _blockedUsers.length,
          'senders': [
            for (final id in _blockedUsers.take(params.i('limit'))) {'@type': 'messageSenderUser', 'user_id': id},
          ],
        };
      case 'setMessageSenderBlockList':
        final userId = params.o('sender_id')?.i('user_id') ?? 0;
        final blockList = params.o('block_list');
        blockList == null ? _blockedUsers.remove(userId) : (_blockedUsers.contains(userId) ? null : _blockedUsers.add(userId));
        Timer.run(() => client.emit({'@type': 'updateChatBlockList', 'chat_id': 1000 + userId, 'block_list': blockList}));
        return ok;
      case 'getAccountTtl':
        return {'@type': 'accountTtl', 'days': _accountTtl};
      case 'setAccountTtl':
        _accountTtl = params.o('ttl')?.i('days') ?? _accountTtl;
        return ok;
      case 'getScopeNotificationSettings':
        return _scopeNotifications[params.o('scope')?.type] ?? {'@type': 'scopeNotificationSettings', 'mute_for': 0, 'show_preview': true};
      case 'setScopeNotificationSettings':
        _scopeNotifications[params.o('scope')?.type ?? ''] = params.o('notification_settings') ?? const {};
        Timer.run(
          () => client.emit({'@type': 'updateScopeNotificationSettings', 'scope': params['scope'], 'notification_settings': params['notification_settings']}),
        );
        return ok;
      case 'setChatNotificationSettings':
        _chats[chatId]?['notification_settings'] = params['notification_settings'];
        Timer.run(() => client.emit({'@type': 'updateChatNotificationSettings', 'chat_id': chatId, 'notification_settings': params['notification_settings']}));
        return ok;
      case 'searchChatMembers':
        final q = params.s('query').toLowerCase();
        return {
          '@type': 'chatMembers',
          'members': [
            for (final m in _groupMembers)
              if ((() {
                final u = m.o('member_id')!.i('user_id');
                final name = {1: '我', 2: '林 晓彤 xiaotong', 3: 'alex chen', 4: '王 磊', 6: '周 敏'}[u] ?? '';
                return q.isEmpty || name.contains(q);
              })())
                m,
          ],
        };
      case 'sendMessageAlbum':
        final sent = <Json>[];
        final albumId = '$_nextId';
        for (final c in params.l('input_message_contents')) {
          final m = _message(chatId, _me, _toContent(c), out: true, extra: {'media_album_id': albumId, ..._inThread(chatId, params), ..._pendingIfMedia(c)});
          (_messages[chatId] ??= []).insert(0, m);
          sent.add(m);
        }
        _countComment(chatId, params);
        Timer.run(() {
          for (final m in sent) {
            client.emit({'@type': 'updateNewMessage', 'message': m});
            _simulateUpload(chatId, m, last: identical(m, sent.last));
          }
        });
        return {'@type': 'messages', 'messages': sent};
      case 'getMe':
        return Map<String, dynamic>.from(_meUser);
      case 'loadChats':
        throw TdError(404, 'Not Found');
      case 'clearImportedContacts':
      case 'closeSecretChat':
        return ok;
      case 'getChat':
        return _chats[chatId] ?? (throw TdError(404, 'Chat not found'));
      case 'getForumTopics':
        final q = params.s('query').toLowerCase();
        final list = [
          for (final t in _topics.values)
            if (q.isEmpty || t.o('info')!.s('name').toLowerCase().contains(q)) _topicJson(t),
        ]..sort(_byTopicOrder);
        return {
          '@type': 'forumTopics',
          'total_count': list.length,
          'topics': list,
          'next_offset_date': 0,
          'next_offset_message_id': 0,
          'next_offset_forum_topic_id': 0,
        };
      case 'getForumTopic':
        final t = _topics[params.i('forum_topic_id')];
        if (chatId != _forum || t == null) throw TdError(400, 'Topic not found');
        return _topicJson(t);
      case 'getForumTopicHistory':
        final all = [
          for (final m in _messages[chatId] ?? const <Json>[])
            if (_topicIdOf(m) == params.i('forum_topic_id')) m,
        ];
        final from = params.i('from_message_id');
        var index = from == 0 ? 0 : all.indexWhere((m) => m.i('id') < from);
        if (index < 0) index = all.length;
        final start = (index + params.i('offset')).clamp(0, all.length);
        final list = all.skip(start).take(params.i('limit')).toList();
        return {'@type': 'messages', 'total_count': list.length, 'messages': list};
      case 'createForumTopic':
        final id = _topics.keys.reduce((a, b) => a > b ? a : b) + 1;
        final info = _topicInfo(id, params.s('name'), creator: _me, color: params.o('icon')?.i('color') ?? 0x6FB9F0, ago: 0);
        _topics[id] = _topicState(info);
        _topicNote(id, {'@type': 'messageForumTopicCreated', 'name': info.s('name'), 'is_name_implicit': false, 'icon': info['icon']});
        Timer.run(() => client.emit({'@type': 'updateForumTopicInfo', 'info': info}));
        return info;
      case 'editForumTopic':
        final info = _topics[params.i('forum_topic_id')]!.o('info')!..['name'] = params.s('name');
        _topicNote(info.i('forum_topic_id'), {
          '@type': 'messageForumTopicEdited',
          'name': params.s('name'),
          'edit_icon_custom_emoji_id': false,
          'icon_custom_emoji_id': '0',
        });
        Timer.run(() => client.emit({'@type': 'updateForumTopicInfo', 'info': info}));
        return ok;
      case 'toggleForumTopicIsClosed':
        final info = _topics[params.i('forum_topic_id')]!.o('info')!..['is_closed'] = params.b('is_closed');
        _topicNote(info.i('forum_topic_id'), {'@type': 'messageForumTopicIsClosedToggled', 'is_closed': params.b('is_closed')});
        Timer.run(() => client.emit({'@type': 'updateForumTopicInfo', 'info': info}));
        return ok;
      case 'toggleForumTopicIsPinned':
        final t = _topics[params.i('forum_topic_id')]!..['is_pinned'] = params.b('is_pinned');
        _emitTopic(t);
        return ok;
      case 'setForumTopicNotificationSettings':
        final t = _topics[params.i('forum_topic_id')]!..['notification_settings'] = params['notification_settings'];
        _emitTopic(t);
        return ok;
      case 'readAllForumTopicMentions':
      case 'readAllForumTopicReactions':
        final t = _topics[params.i('forum_topic_id')]!;
        t[type == 'readAllForumTopicMentions' ? 'unread_mention_count' : 'unread_reaction_count'] = 0;
        _emitTopic(t);
        return ok;
      case 'deleteForumTopic':
        final id = params.i('forum_topic_id');
        _topics.remove(id);
        final ids = [
          for (final m in _messages[chatId] ?? const <Json>[])
            if (_topicIdOf(m) == id) m.i('id'),
        ];
        _messages[chatId]?.removeWhere((m) => ids.contains(m.i('id')));
        Timer.run(() => client.emit({'@type': 'updateDeleteMessages', 'chat_id': chatId, 'message_ids': ids, 'is_permanent': true, 'from_cache': false}));
        return ok;
      case 'getForumTopicLink':
        return {'@type': 'messageLink', 'link': 'https://t.me/c/1035/${params.i('forum_topic_id')}', 'is_public': false};
      case 'resendMessages':
        // The second try goes through, a moment later.
        final list = _messages[chatId] ?? const <Json>[];
        final again = <Json>[];
        for (final id in params.li('message_ids')) {
          final index = list.indexWhere((m) => m.i('id') == id && m.o('sending_state')?.type == 'messageSendingStateFailed');
          if (index < 0) continue;
          final pending = list[index] = Json.of(list[index])..['sending_state'] = {'@type': 'messageSendingStatePending', 'sending_id': 0};
          again.add(pending);
          Timer(const Duration(milliseconds: 600), () {
            final at = list.indexWhere((m) => m.i('id') == id);
            if (at < 0) return;
            // Sent now, so it is the newest message of the chat.
            final sent = Json.of(list.removeAt(at))
              ..remove('sending_state')
              ..['id'] = _nextId += 1 << 20
              ..['date'] = DateTime.now().millisecondsSinceEpoch ~/ 1000;
            list.insert(0, sent);
            client.emit({'@type': 'updateMessageSendSucceeded', 'message': sent, 'old_message_id': id});
            client.emit({'@type': 'updateChatLastMessage', 'chat_id': chatId, 'last_message': sent, 'positions': const <dynamic>[]});
          });
        }
        return {'@type': 'messages', 'total_count': again.length, 'messages': again};
      case 'toggleChatIsPinned':
        // As Telegram does it: five pinned chats in the main list, a hundred in the
        // archive or a folder, and a refusal past that.
        final chat = _chats[chatId];
        if (chat == null) throw TdError(400, 'Chat not found');
        final list = params.o('chat_list')!;
        bool inList(dynamic p) => (p as Json).o('list')?.type == list.type && p.o('list')?.i('chat_folder_id') == list.i('chat_folder_id');
        final at = chat.l('positions').indexWhere(inList);
        if (at < 0) throw TdError(400, 'Chat not in the list');
        final position = chat.l('positions')[at], pin = params.b('is_pinned');
        if (position.b('is_pinned') == pin) return ok;
        final pinnedNow = _chats.values.where((c) => c.l('positions').any((p) => inList(p) && p.b('is_pinned'))).length;
        if (pin && pinnedNow >= (list.type == 'chatListMain' ? 5 : 100)) throw TdError(400, 'The maximum number of pinned chats exceeded');
        final order = int.parse(position.s('order')) + (pin ? 2000000000 : -2000000000);
        final moved = <String, dynamic>{...position, 'order': '$order', 'is_pinned': pin};
        chat['positions'] = [...chat.l('positions')]..[at] = moved;
        Timer.run(() => client.emit({'@type': 'updateChatPosition', 'chat_id': chatId, 'position': moved}));
        return ok;
      case 'toggleChatViewAsTopics':
        _chats[chatId]?['view_as_topics'] = params.b('view_as_topics');
        Timer.run(() => client.emit({'@type': 'updateChatViewAsTopics', 'chat_id': chatId, 'view_as_topics': params.b('view_as_topics')}));
        return ok;
      case 'getMessageEffect':
        final id = params.i('effect_id');
        if (!DemoEmoji.effects.containsKey(id)) throw TdError(404, 'Not Found');
        return _effect(id);
      case 'getCustomEmojiStickers':
        return {
          '@type': 'stickers',
          'stickers': [
            for (final id in params.li('custom_emoji_ids'))
              if (DemoEmoji.plain.containsKey(id)) _customEmoji(id),
          ],
        };
      case 'searchChatMessages' when params.o('filter')?.type == 'searchMessagesFilterPinned':
        final topic = params.o('topic_id');
        final hits = [
          for (final m in _messages[chatId] ?? const <Json>[])
            if (m.b('is_pinned') && (topic == null || _topicIdOf(m) == topic.i('forum_topic_id'))) m,
        ];
        return {'@type': 'foundChatMessages', 'total_count': hits.length, 'messages': hits, 'next_from_message_id': 0};
      case 'viewMessages' when params.o('source')?.type == 'messageSourceForumTopicHistory':
        final first = (_messages[chatId] ?? const <Json>[]).where((m) => params.li('message_ids').contains(m.i('id'))).firstOrNull;
        final t = first == null ? null : _topics[_topicIdOf(first)];
        if (t != null && t.i('unread_count') > 0) {
          t['unread_count'] = 0;
          t['last_read_inbox_message_id'] = _topicJson(t).o('last_message')?.i('id') ?? 0;
          _emitTopic(t);
          final left = _topics.values.fold(0, (n, t) => n + t.i('unread_count'));
          _chats[chatId]?['unread_count'] = left;
          Timer.run(
            () => client.emit({
              '@type': 'updateChatReadInbox',
              'chat_id': chatId,
              'last_read_inbox_message_id': left == 0 ? _messages[chatId]!.first.i('id') : _chats[chatId]!.i('last_read_inbox_message_id'),
              'unread_count': left,
            }),
          );
        }
        return ok;
      case 'loadSavedMessagesTopics':
        for (final id in _savedTopicIds) {
          _emitSavedTopic(id);
        }
        Timer.run(() => client.emit({'@type': 'updateSavedMessagesTopicCount', 'topic_count': _savedTopicIds.length}));
        return ok;
      case 'getSavedMessagesTopicHistory':
        final all = [
          for (final m in _messages[1001] ?? const <Json>[])
            if (m.o('topic_id')?.i('saved_messages_topic_id') == params.i('saved_messages_topic_id')) m,
        ];
        final from = params.i('from_message_id');
        var index = from == 0 ? 0 : all.indexWhere((m) => m.i('id') < from);
        if (index < 0) index = all.length;
        final start = (index + params.i('offset')).clamp(0, all.length);
        final list = all.skip(start).take(params.i('limit')).toList();
        return {'@type': 'messages', 'total_count': list.length, 'messages': list};
      case 'toggleSavedMessagesTopicIsPinned':
        final id = params.i('saved_messages_topic_id');
        params.b('is_pinned') ? _pinnedSaved.add(id) : _pinnedSaved.remove(id);
        _emitSavedTopic(id);
        return ok;
      case 'deleteSavedMessagesTopicHistory':
        final id = params.i('saved_messages_topic_id');
        final gone = [
          for (final m in _messages[1001] ?? const <Json>[])
            if (m.o('topic_id')?.i('saved_messages_topic_id') == id) m.i('id'),
        ];
        _messages[1001]?.removeWhere((m) => gone.contains(m.i('id')));
        Timer.run(() => client.emit({'@type': 'updateDeleteMessages', 'chat_id': 1001, 'message_ids': gone, 'is_permanent': true, 'from_cache': false}));
        _emitSavedTopic(id);
        return ok;
      case 'getChatHistory':
        // Like TDLib: position 0 is the first message older than from_message_id, and a
        // negative offset moves the start of the page towards newer messages.
        final all = _messages[chatId] ?? const <Json>[];
        final from = params.i('from_message_id');
        var index = from == 0 ? 0 : all.indexWhere((m) => m.i('id') < from);
        if (index < 0) index = all.length;
        final start = (index + params.i('offset')).clamp(0, all.length);
        final list = all.skip(start).take(params.i('limit')).toList();
        return {'@type': 'messages', 'total_count': list.length, 'messages': list};
      case 'getOption' when params.s('name') == 'animation_search_bot_username':
        return {'@type': 'optionValueString', 'value': 'gif'};
      case 'getSavedAnimations':
        return {'@type': 'animations', 'animations': _savedGifs};
      case 'addSavedAnimation':
      case 'removeSavedAnimation':
        final a = _gifByFile(params.o('animation')?.i('id') ?? 0);
        if (a == null) throw TdError(400, 'Animation not found');
        _savedGifs.removeWhere((g) => identical(g, a));
        if (type == 'addSavedAnimation') _savedGifs.insert(0, a);
        return ok;
      case 'getInlineQueryResults':
        // The GIF bot: trending (everything) for nothing, else what the words match; four a page.
        final q = params.s('query').trim().toLowerCase();
        final all = [
          for (final (i, (words, a)) in _gifs.indexed)
            if (q.isEmpty || words.toLowerCase().contains(q)) (i, a),
        ];
        final from = int.tryParse(params.s('offset')) ?? 0;
        final page = all.skip(from).take(4).toList();
        return {
          '@type': 'inlineQueryResults',
          'inline_query_id': '77',
          'results': [
            for (final (i, a) in page) {'@type': 'inlineQueryResultAnimation', 'id': 'g$i', 'animation': a, 'title': ''},
          ],
          'next_offset': from + 4 < all.length ? '${from + 4}' : '',
        };
      case 'sendInlineQueryResultMessage':
        final gif = _gifs[int.parse(params.s('result_id').substring(1))].$2;
        final m = _message(
          chatId,
          _me,
          {'@type': 'messageAnimation', 'animation': gif, 'caption': _text('')},
          out: true,
          extra: {
            if (params.o('reply_to') != null)
              'reply_to': {'@type': 'messageReplyToMessage', 'chat_id': chatId, 'message_id': params.o('reply_to')!.i('message_id')},
            ..._inThread(chatId, params),
          },
        );
        (_messages[chatId] ??= []).insert(0, m);
        _countComment(chatId, params);
        Timer.run(() {
          client.emit({'@type': 'updateNewMessage', 'message': m});
          client.emit({'@type': 'updateChatLastMessage', 'chat_id': chatId, 'last_message': m, 'positions': const <dynamic>[]});
        });
        return m;
      case 'getMessageThread':
        final (group, starter) = _threads[params.i('message_id')] ?? (throw TdError(400, 'Message has no thread'));
        final copy = _messages[group]!.firstWhere((m) => m.i('id') == starter);
        return {
          '@type': 'messageThreadInfo',
          'chat_id': group,
          'message_thread_id': starter,
          'reply_info': copy.o('interaction_info')?['reply_info'],
          'unread_message_count': 0,
          'messages': [copy],
        };
      case 'getMessageThreadHistory':
        // The thread's replies, newest first, paged like getChatHistory; not the post itself.
        final thread = params.i('message_id');
        final all = [
          for (final m in _messages[chatId] ?? const <Json>[])
            if (m.o('topic_id')?.i('message_thread_id') == thread) m,
        ]..sort((a, b) => b.i('id').compareTo(a.i('id')));
        final from = params.i('from_message_id');
        var index = from == 0 ? 0 : all.indexWhere((m) => m.i('id') < from);
        if (index < 0) index = all.length;
        final start = (index + params.i('offset')).clamp(0, all.length);
        final list = all.skip(start).take(params.i('limit')).toList();
        return {'@type': 'messages', 'total_count': list.length, 'messages': list};
      case 'getMessage':
        return (_messages[chatId] ?? const <Json>[]).firstWhere((m) => m.i('id') == params.i('message_id'), orElse: () => throw TdError(404, 'Not found'));
      case 'parseMarkdown':
        // TDLib's own parser, which needs no account: what is sent looks as it will for real.
        return TdLib.instance().then((lib) => lib.execute({'@type': 'parseMarkdown', 'text': params['text']}) ?? params.o('text') ?? _text(''));
      case 'setChatMessageAutoDeleteTime':
        final time = params.i('message_auto_delete_time');
        _chats[chatId]?['message_auto_delete_time'] = time;
        final note = _message(chatId, _me, {'@type': 'messageChatSetMessageAutoDeleteTime', 'message_auto_delete_time': time, 'from_user_id': _me}, out: true);
        (_messages[chatId] ??= []).insert(0, note);
        Timer.run(() {
          client.emit({'@type': 'updateChatMessageAutoDeleteTime', 'chat_id': chatId, 'message_auto_delete_time': time});
          client.emit({'@type': 'updateNewMessage', 'message': note});
          client.emit({'@type': 'updateChatLastMessage', 'chat_id': chatId, 'last_message': note, 'positions': const <dynamic>[]});
        });
        return ok;
      case 'sendMessage' when params.o('options')?.o('scheduling_state') != null:
        final m = _message(
          chatId,
          _me,
          _toContent(params.o('input_message_content') ?? const {}),
          out: true,
          extra: {'scheduling_state': params.o('options')!.o('scheduling_state')},
        );
        (_scheduled[chatId] ??= []).add(m);
        Timer.run(() {
          client.emit({'@type': 'updateNewMessage', 'message': Json.of(m)});
          client.emit({'@type': 'updateChatHasScheduledMessages', 'chat_id': chatId, 'has_scheduled_messages': true});
        });
        return m;
      case 'sendMessage':
        final m = _message(
          chatId,
          _me,
          _toContent(params.o('input_message_content') ?? const {}),
          out: true,
          extra: {
            if ((_chats[chatId]?.i('message_auto_delete_time') ?? 0) > 0 && _chats[chatId]?.o('type')?.type == 'chatTypeSecret')
              'self_destruct_type': {'@type': 'messageSelfDestructTypeTimer', 'self_destruct_time': _chats[chatId]!.i('message_auto_delete_time')},
            if (params.o('reply_to') != null)
              'reply_to': {
                '@type': 'messageReplyToMessage',
                'chat_id': chatId,
                'message_id': params.o('reply_to')!.i('message_id'),
                if (params.o('reply_to')!.o('quote') case final q?)
                  'quote': {'@type': 'textQuote', 'text': q.o('text'), 'position': q.i('position'), 'is_manual': true},
              },
            ..._inThread(chatId, params),
            ..._pendingIfMedia(params.o('input_message_content') ?? const {}),
            if ((params.o('options')?.i('effect_id') ?? 0) != 0) 'effect_id': params.o('options')!.s('effect_id'),
          },
        );
        (_messages[chatId] ??= []).insert(0, m);
        if (chatId == 1001) _emitSavedTopic(_myNotes);
        _countComment(chatId, params);
        Timer.run(() {
          client.emit({'@type': 'updateNewMessage', 'message': m});
          client.emit({'@type': 'updateChatLastMessage', 'chat_id': chatId, 'last_message': m, 'positions': const <dynamic>[]});
          _simulateUpload(chatId, m);
        });
        _playOtherSide(chatId, m.o('content')?.o('text')?.s('text') ?? '');
        return m;
      case 'editMessageMedia':
        final m = (_messages[chatId] ?? const <Json>[]).firstWhere(
          (m) => m.i('id') == params.i('message_id'),
          orElse: () => throw TdError(400, 'MESSAGE_NOT_FOUND'),
        );
        final content = _toContent(params.o('input_message_content') ?? const {});
        m['content'] = content;
        m['edit_date'] = _now;
        Timer.run(() {
          client.emit({'@type': 'updateMessageContent', 'chat_id': chatId, 'message_id': m.i('id'), 'new_content': content});
          client.emit({'@type': 'updateMessageEdited', 'chat_id': chatId, 'message_id': m.i('id'), 'edit_date': _now, 'reply_markup': null});
        });
        return m;
      case 'getMessageProperties':
        // In a chat that restricts saving, as TDLib says: no saving or forwarding.
        final open = !(_chats[chatId]?.b('has_protected_content') ?? false);
        // A message that never reached Telegram can only be sent again or deleted.
        final unsent = (_messages[chatId] ?? const <Json>[]).any((m) => m.i('id') == params.i('message_id') && m.o('sending_state') != null);
        if (unsent) return {'@type': 'messageProperties', 'can_be_deleted_only_for_self': true, 'can_be_copied': true, 'can_be_saved': true};
        return {
          '@type': 'messageProperties',
          for (final k in ['can_be_replied', 'can_be_pinned', 'can_be_deleted_only_for_self', 'can_be_deleted_for_all_users']) k: true,
          // One's own messages, and the posts of the channel this account runs.
          'can_be_edited': chatId == -1032 || (_messages[chatId] ?? const <Json>[]).any((m) => m.i('id') == params.i('message_id') && m.b('is_outgoing')),
          // Only messages of supergroups and channels have links.
          'can_get_link': _chats[chatId]?.o('type')?.type == 'chatTypeSupergroup',
          'can_be_forwarded': open,
          // Posts of the channel this account runs.
          'can_get_statistics': chatId == -1032,
          ..._readProperties(chatId, params.i('message_id')),
          'can_be_saved': open,
          'can_be_copied': open,
          'can_report_chat':
              _chats[chatId]?.o('type')?.type != 'chatTypeSecret' &&
              !(_messages[chatId] ?? const <Json>[]).any((m) => m.i('id') == params.i('message_id') && m.b('is_outgoing')),
        };
      case 'deleteMessages' when _scheduled[chatId]?.any((m) => params.li('message_ids').contains(m.i('id'))) ?? false:
        _scheduled[chatId]!.removeWhere((m) => params.li('message_ids').contains(m.i('id')));
        Timer.run(() {
          client.emit({'@type': 'updateDeleteMessages', 'chat_id': chatId, 'message_ids': params.li('message_ids'), 'is_permanent': true, 'from_cache': false});
          if (_scheduled[chatId]!.isEmpty) client.emit({'@type': 'updateChatHasScheduledMessages', 'chat_id': chatId, 'has_scheduled_messages': false});
        });
        return ok;
      case 'deleteMessages':
        final ids = params.li('message_ids');
        _messages[chatId]?.removeWhere((m) => ids.contains(m.i('id')));
        Timer.run(() => client.emit({'@type': 'updateDeleteMessages', 'chat_id': chatId, 'message_ids': ids, 'is_permanent': true, 'from_cache': false}));
        return ok;
      case 'readChatList':
        for (final id in _chats.keys.toList()) {
          final chat = _chats[id]!;
          if (chat.i('unread_count') == 0 && chat.i('unread_mention_count') == 0) continue;
          chat['unread_count'] = 0;
          chat['unread_mention_count'] = 0;
          Timer.run(() {
            client.emit({
              '@type': 'updateChatReadInbox',
              'chat_id': id,
              'last_read_inbox_message_id': _messages[id]?.firstOrNull?.i('id') ?? 0,
              'unread_count': 0,
            });
            client.emit({'@type': 'updateChatUnreadMentionCount', 'chat_id': id, 'unread_mention_count': 0});
          });
        }
        // As Telegram does once the chats are read: nothing left to count.
        Timer.run(() {
          for (final list in [
            {'@type': 'chatListMain'},
            {'@type': 'chatListFolder', 'chat_folder_id': 1},
            {'@type': 'chatListFolder', 'chat_folder_id': 2},
          ]) {
            client.emit({'@type': 'updateUnreadChatCount', 'chat_list': list, 'unread_count': 0});
          }
        });
        return ok;
      case 'viewMessages':
        Timer.run(
          () => client.emit({
            '@type': 'updateChatReadInbox',
            'chat_id': chatId,
            'last_read_inbox_message_id': _messages[chatId]?.firstOrNull?.i('id') ?? 0,
            'unread_count': 0,
          }),
        );
        // Mentions seen are read, as TDLib reports them.
        for (final id in params.li('message_ids')) {
          final m = _find(chatId, id);
          if (m == null || !m.b('contains_unread_mention')) continue;
          m['contains_unread_mention'] = false;
          final chat = _chats[chatId];
          final left = ((chat?.i('unread_mention_count') ?? 1) - 1).clamp(0, 1 << 30);
          chat?['unread_mention_count'] = left;
          Timer.run(() {
            client.emit({'@type': 'updateMessageMentionRead', 'chat_id': chatId, 'message_id': id, 'unread_mention_count': left});
          });
        }
        _burnLater(chatId);
        return ok;
      case 'getInstalledStickerSets' when params.o('sticker_type')?.type == 'stickerTypeCustomEmoji':
        return {
          '@type': 'stickerSets',
          'total_count': 1,
          'sets': [
            {
              '@type': 'stickerSetInfo',
              'id': '9100',
              'title': 'CCGram 演示表情',
              'name': 'ccgram_demo_emoji',
              'is_installed': true,
              'size': DemoEmoji.plain.length,
              'covers': [_customEmoji(DemoEmoji.star)],
            },
          ],
        };
      case 'getStickerSet' when params.i('set_id') == 9100:
        return {
          '@type': 'stickerSet',
          'id': '9100',
          'title': 'CCGram 演示表情',
          'name': 'ccgram_demo_emoji',
          'is_installed': true,
          'sticker_type': {'@type': 'stickerTypeCustomEmoji'},
          'stickers': [for (final id in DemoEmoji.plain.keys) _customEmoji(id)],
        };
      case 'getInstalledStickerSets':
        return _stickerSetList(_stickerSets.where((s) => s.b('is_installed')));
      case 'getTrendingStickerSets':
        return {..._stickerSetList(_stickerSets), '@type': 'trendingStickerSets', 'is_premium': false};
      case 'searchInstalledStickerSets':
        return _stickerSetList(_stickerSets.where((s) => s.b('is_installed') && _stickerSetMatches(s, params.s('query'))));
      case 'searchStickerSets':
        return _stickerSetList(_stickerSets.where((s) => !s.b('is_installed') && _stickerSetMatches(s, params.s('query'))));
      case 'getStickerSet':
        return _stickerSets.firstWhere((s) => s.i('id') == params.i('set_id'), orElse: () => throw TdError(404, 'Sticker set not found'));
      case 'searchStickerSet':
        return _stickerSets.firstWhere(
          (s) => s.s('name').toLowerCase() == params.s('name').toLowerCase(),
          orElse: () => throw TdError(404, 'Sticker set not found'),
        );
      case 'changeStickerSet':
        for (final set in _stickerSets) {
          if (set.i('id') != params.i('set_id')) continue;
          set['is_installed'] = params.b('is_installed');
          set['is_archived'] = params.b('is_archived');
        }
        return ok;
      case 'getArchivedStickerSets':
        return _stickerSetList(_stickerSets.where((s) => s.b('is_archived')));
      case 'searchStickers':
        final emojis = params.s('emojis');
        final query = params.s('query');
        return {
          '@type': 'stickers',
          'stickers': [
            for (final set in _stickerSets)
              for (final st in set.l('stickers'))
                if ((emojis.isNotEmpty && emojis.contains(st.s('emoji'))) || (query.isNotEmpty && _stickerSetMatches(set, query))) st,
          ],
        };
      case 'getFavoriteStickers':
        return {'@type': 'stickers', 'stickers': _favoriteStickers};
      case 'addFavoriteSticker':
        final st = _stickerById(params.o('sticker')?.i('id') ?? 0);
        if (st != null && !_favoriteStickers.contains(st)) _favoriteStickers.insert(0, st);
        return ok;
      case 'removeFavoriteSticker':
        _favoriteStickers.removeWhere((st) => st.o('sticker')?.i('id') == params.o('sticker')?.i('id'));
        return ok;
      case 'createCall':
        final id = _nextCallId++;
        _calls[id] = {'@type': 'call', 'id': id, 'user_id': params.i('user_id'), 'is_outgoing': true, 'is_video': params.b('is_video')};
        Timer.run(() => _callState(id, {'@type': 'callStatePending', 'is_created': true, 'is_received': false}));
        _answerDemoCall(id);
        return {'@type': 'callId', 'id': id};
      case 'acceptCall':
        final id = params.i('call_id');
        Timer(const Duration(milliseconds: 500), () => _callState(id, {'@type': 'callStateExchangingKeys'}));
        Timer(const Duration(milliseconds: 1100), () {
          if (_calls[id]?.o('state')?.type == 'callStateExchangingKeys') _callState(id, _demoReady);
        });
        return ok;
      case 'discardCall':
        final id = params.i('call_id');
        Timer.run(() {
          _callState(id, {
            '@type': 'callStateDiscarded',
            'reason': {'@type': 'callDiscardReasonHungUp'},
            'need_rating': false,
            'need_debug_information': false,
            'need_log': false,
          });
          _calls.remove(id);
        });
        return ok;
      case 'sendCallSignalingData':
        return ok;
      case 'getContacts':
        return {'@type': 'users', 'total_count': _contacts.length, 'user_ids': _contacts.toList()};
      case 'importContacts':
        final ids = <int>[];
        for (final c in params.l('contacts')) {
          final digits = c.s('phone_number').replaceAll(RegExp(r'[^0-9]'), '');
          final match = _people.values.where((u) => u.s('phone_number') == digits).firstOrNull;
          if (match != null) _setContact(match.i('id'), true, first: c.s('first_name'), last: c.s('last_name'));
          ids.add(match?.i('id') ?? 0);
        }
        return {'@type': 'importedContacts', 'user_ids': ids, 'importer_count': List.filled(ids.length, 0)};
      case 'addContact':
        final c = params.o('contact');
        _setContact(params.i('user_id'), true, first: c?.s('first_name'), last: c?.s('last_name'));
        return ok;
      case 'removeContacts':
        for (final id in params.li('user_ids')) {
          _setContact(id, false);
        }
        return ok;
      case 'searchPublicChat':
        final name = params.s('username').toLowerCase();
        final user = _people.values.where((u) => (usernameOfDemo(u) ?? '') == name).firstOrNull;
        if (user == null) throw TdError(404, 'Not Found');
        final known = _chats[1000 + user.i('id')];
        if (known != null) return known;
        final chat = {
          '@type': 'chat',
          'id': 1000 + user.i('id'),
          'title': '${user.s('first_name')} ${user.s('last_name')}'.trim(),
          'type': {'@type': 'chatTypePrivate', 'user_id': user.i('id')},
          'positions': const <dynamic>[],
          'unread_count': 0,
        };
        // As TDLib does: the app hears of a chat before getting it.
        _chats[chat.i('id')] = chat;
        client.emit({'@type': 'updateNewChat', 'chat': Map<String, dynamic>.from(chat)});
        return chat;
      case 'createPrivateChat':
        return _chats[1000 + params.i('user_id')] ?? (throw TdError(400, '演示模式下没有这个对话'));
      case 'searchChats':
      case 'searchChatsOnServer':
      case 'searchPublicChats':
        final q = params.s('query').toLowerCase();
        return {
          '@type': 'chats',
          'chat_ids': [
            for (final c in _chats.values)
              if (c.s('title').toLowerCase().contains(q)) c.i('id'),
          ],
        };
      case 'searchChatMessages' when params.o('filter')?.type == 'searchMessagesFilterPhotoAndVideo':
        // Newest first, from just older than from_message_id on; a negative offset
        // reaches back to newer ones, as TDLib does.
        final media = [
          for (final m in _messages[chatId] ?? const <Json>[])
            if (m.o('content')?.type == 'messagePhoto' || m.o('content')?.type == 'messageVideo') m,
        ]..sort((a, b) => b.i('id').compareTo(a.i('id')));
        final from = params.i('from_message_id');
        var at = from == 0 ? 0 : media.indexWhere((m) => m.i('id') < from);
        if (at < 0) at = media.length;
        final hits = media.skip((at + params.i('offset')).clamp(0, media.length)).take(params.i('limit')).toList();
        return {'@type': 'foundChatMessages', 'total_count': media.length, 'messages': hits, 'next_from_message_id': hits.isEmpty ? 0 : hits.last.i('id')};
      case 'searchMessages':
      case 'searchChatMessages':
        final q = params.s('query').toLowerCase();
        final pool = type == 'searchMessages' ? _messages.values.expand((l) => l) : (_messages[chatId] ?? const <Json>[]);
        final hits = q.isEmpty ? <Json>[] : pool.where((m) => (m.at(['content', 'text', 'text']) as String? ?? '').toLowerCase().contains(q)).toList();
        return {'@type': 'foundMessages', 'messages': hits, 'next_from_message_id': 0, 'next_offset': ''};
      case 'getProxies':
        return {'@type': 'addedProxies', 'proxies': const <dynamic>[]};
      case 'getStorageStatisticsFast':
        return {'@type': 'storageStatisticsFast', 'files_size': 184 * 1024 * 1024, 'file_count': 1290, 'database_size': 23 * 1024 * 1024};
      case 'setEmojiStatus':
        if (!_meUser.b('is_premium')) throw TdError(400, 'PREMIUM_ACCOUNT_REQUIRED');
        _meUser['emoji_status'] = params['emoji_status'];
        _emitMe();
        return ok;
      case 'sendQuickReplyShortcutMessages':
        final sent = [
          for (final q in _business.messagesOf(params.i('shortcut_id'))) _message(chatId, _me, Map<String, dynamic>.from(q.o('content')!), out: true),
        ];
        for (final m in sent) {
          (_messages[chatId] ??= []).insert(0, m);
        }
        Timer.run(() {
          for (final m in sent) {
            client.emit({'@type': 'updateNewMessage', 'message': m});
          }
          if (sent.isNotEmpty) client.emit({'@type': 'updateChatLastMessage', 'chat_id': chatId, 'last_message': sent.last, 'positions': const <dynamic>[]});
        });
        return {'@type': 'messages', 'total_count': sent.length, 'messages': sent};
      case 'getUserFullInfo':
        return {
          '@type': 'userFullInfo',
          if (params.i('user_id') == _me) 'business_info': _business.info,
          ..._more.fullInfoFor(params.i('user_id')),
          'bio': _text(params.i('user_id') == _me ? _bio : '喜欢徒步和摄影 🏔️'),
          if (params.i('user_id') == 10)
            'bot_info': {
              '@type': 'botInfo',
              'menu_button': {'@type': 'botMenuButton', 'text': '菜单', 'url': 'https://coffee.demo/menu'},
              'commands': [
                for (final (c, d) in [('start', '开始'), ('help', '帮助')]) {'@type': 'botCommand', 'command': c, 'description': d},
              ],
            },
          if (params.i('user_id') == 5)
            'bot_info': {
              '@type': 'botInfo',
              'commands': [
                for (final (c, d) in [('start', '开始使用'), ('subscribe', '订阅一个 RSS 源'), ('list', '查看已订阅的源'), ('help', '帮助')])
                  {'@type': 'botCommand', 'command': c, 'description': d},
              ],
            },
        };
      case 'getSupergroupFullInfo':
        final id = params.i('supergroup_id');
        return {
          '@type': 'supergroupFullInfo',
          'description': switch (id) {
            32 => '每天一张好照片。',
            31 => 'Flutter 开发者的交流群，欢迎提问。',
            _ => '每天精选科技新闻。',
          },
          'member_count': switch (id) {
            32 => 51200,
            31 => 2360,
            _ => 128400,
          },
          'can_get_members': false,
          // The channel this account runs, and the group it helps run.
          'can_get_statistics': id == 31 || id == 32,
        };
      case 'getChatStatistics':
        return switch (chatId) {
          -1032 => DemoStats.channel(_now, [for (final m in _messages[-1032] ?? const <Json>[]) m.i('id')]),
          -1031 => DemoStats.group(_now),
          _ => throw TdError(400, 'STATS_UNAVAILABLE'),
        };
      case 'getStatisticalGraph':
        return DemoStats.graph(_now, params.s('token'), params.i('x'));
      case 'getMessageStatistics':
        final post = (_messages[chatId] ?? const <Json>[]).firstWhere(
          (m) => m.i('id') == params.i('message_id'),
          orElse: () => throw TdError(404, 'Not found'),
        );
        return DemoStats.message(_now, post.i('date'));
      case 'getMessagePublicForwards':
        final views = (_messages[-1030]?.first.o('interaction_info')?.i('view_count') ?? 0) ~/ 3;
        return {
          '@type': 'publicForwards',
          'total_count': 1,
          'next_offset': '',
          'forwards': [
            {
              '@type': 'publicForwardMessage',
              'message': _message(
                -1030,
                0,
                _msgText('转自每日一图'),
                ago: 3000,
                channel: true,
                extra: {
                  'interaction_info': {'@type': 'messageInteractionInfo', 'view_count': views},
                },
              ),
            },
          ],
        };
      case 'getMessages':
        final ids = params.li('message_ids');
        return {
          '@type': 'messages',
          'total_count': ids.length,
          'messages': [for (final id in ids) (_messages[chatId] ?? const <Json>[]).where((m) => m.i('id') == id).firstOrNull],
        };
      case 'getBasicGroupFullInfo':
        return {
          '@type': 'basicGroupFullInfo',
          'description': _groupDescription,
          'members': [for (final m in _groupMembers) Map<String, dynamic>.from(m)],
          if (_groupLink.isNotEmpty) 'invite_link': {'@type': 'chatInviteLink', 'invite_link': _groupLink, 'is_primary': true},
        };
      case 'setChatTitle':
        _chats[chatId]?['title'] = params.s('title');
        Timer.run(() => client.emit({'@type': 'updateChatTitle', 'chat_id': chatId, 'title': params.s('title')}));
        return ok;
      case 'setChatDescription':
        _groupDescription = params.s('description');
        return ok;
      case 'setChatPhoto':
        return ok;
      case 'setChatPermissions':
        final permissions = params.o('permissions');
        _chats[chatId]?['permissions'] = permissions;
        Timer.run(() => client.emit({'@type': 'updateChatPermissions', 'chat_id': chatId, 'permissions': permissions}));
        return ok;
      case 'replacePrimaryChatInviteLink':
        _groupLink = 'https://t.me/+Demo${DateTime.now().millisecondsSinceEpoch % 100000}';
        return {'@type': 'chatInviteLink', 'invite_link': _groupLink, 'is_primary': true};
      case 'addChatMember':
      case 'addChatMembers':
        final ids = type == 'addChatMember' ? [params.i('user_id')] : params.li('user_ids');
        for (final id in ids) {
          if (_groupMembers.every((m) => m.o('member_id')?.i('user_id') != id)) _groupMembers.add(_groupMember(id, 'chatMemberStatusMember'));
        }
        return {'@type': 'failedToAddMembers', 'failed_to_add_members': const <dynamic>[]};
      case 'setChatMemberStatus':
        final userId = params.o('member_id')?.i('user_id') ?? 0;
        final status = params.o('status') ?? const <String, dynamic>{};
        if (status.type == 'chatMemberStatusLeft' || status.type == 'chatMemberStatusBanned') {
          _groupMembers.removeWhere((m) => m.o('member_id')?.i('user_id') == userId);
        } else {
          for (final m in _groupMembers) {
            if (m.o('member_id')?.i('user_id') == userId) m['status'] = status;
          }
        }
        return ok;
      case 'createNewBasicGroupChat':
      case 'createNewSupergroupChat':
        final channel = params.b('is_channel');
        final groupId = 900 + _chats.length;
        final newId = channel ? -1000000 - groupId : -groupId;
        _addChat(
          newId,
          params.s('title'),
          channel ? {'@type': 'chatTypeSupergroup', 'supergroup_id': groupId, 'is_channel': true} : {'@type': 'chatTypeBasicGroup', 'basic_group_id': groupId},
          [
            _message(
              newId,
              _me,
              {'@type': channel ? 'messageSupergroupChatCreate' : 'messageBasicGroupChatCreate', 'title': params.s('title')},
              out: true,
              channel: channel,
            ),
          ],
        );
        client.emit({
          '@type': channel ? 'updateSupergroup' : 'updateBasicGroup',
          channel ? 'supergroup' : 'basic_group': {
            'id': groupId,
            'member_count': 1,
            'is_channel': channel,
            'status': {'@type': 'chatMemberStatusCreator'},
          },
        });
        client.emit({'@type': 'updateNewChat', 'chat': _chats[newId]});
        return channel ? _chats[newId]! : {'@type': 'createdBasicGroupChat', 'chat_id': newId};
      case 'deleteChatHistory':
        final gone = [for (final m in _messages.remove(chatId) ?? const <Json>[]) m.i('id')];
        if (params.b('remove_from_chat_list')) {
          final chat = _chats.remove(chatId);
          if (chat != null) {
            Timer.run(() {
              for (final p in chat.l('positions')) {
                client.emit({
                  '@type': 'updateChatPosition',
                  'chat_id': chatId,
                  'position': {'@type': 'chatPosition', 'list': p['list'], 'order': '0'},
                });
              }
            });
          }
        }
        Timer.run(() {
          if (gone.isNotEmpty) {
            client.emit({'@type': 'updateDeleteMessages', 'chat_id': chatId, 'message_ids': gone, 'is_permanent': true, 'from_cache': false});
          }
          client.emit({'@type': 'updateChatLastMessage', 'chat_id': chatId, 'positions': const <dynamic>[]});
        });
        return ok;
      case 'deleteChat':
      case 'leaveChat':
        final chat = _chats.remove(chatId);
        if (chat != null) {
          Timer.run(
            () => client.emit({
              '@type': 'updateChatPosition',
              'chat_id': chatId,
              'position': {
                '@type': 'chatPosition',
                'list': {'@type': 'chatListMain'},
                'order': '0',
              },
            }),
          );
        }
        return ok;
      case 'openChat':
        _burnLater(chatId);
        return ok;
      case 'reportChat':
        final option = params.s('option_id');
        if (option.isEmpty) {
          return {
            '@type': 'reportChatResultOptionRequired',
            'title': '举报原因',
            'options': [
              for (final (id, text) in _reportOptions) {'@type': 'reportOption', 'id': id, 'text': text},
            ],
          };
        }
        if (option == _reportOptions.last.$1 && params.s('text').isEmpty) {
          return {'@type': 'reportChatResultTextRequired', 'option_id': option, 'is_optional': false};
        }
        return {'@type': 'reportChatResultOk'};
      case 'deleteAccount':
        if (_password.isNotEmpty) _checkDemoPassword(params.s('password'));
        return ok;
      case 'getCallbackQueryAnswer':
        return {'@type': 'callbackQueryAnswer', 'text': '演示模式：按钮已点击', 'show_alert': false, 'url': ''};
      case 'getMessageLink':
        return {'@type': 'messageLink', 'link': 'https://t.me/c/demo/1', 'is_public': false};
      case 'downloadFile':
        // As a non-Premium account would hear it once its downloads are throttled;
        // only for a file the user asked for, not the thumbnails loading on their own.
        if (params.i('priority') >= 20) {
          Timer.run(() {
            client.emit({
              '@type': 'updateOption',
              'name': 'premium_download_speedup',
              'value': {'@type': 'optionValueInteger', 'value': '10'},
            });
            client.emit({'@type': 'updateSpeedLimitNotification', 'is_upload': false});
          });
        }
        throw TdError(400, '演示模式下没有可下载的文件');
      case 'recognizeSpeech':
        throw TdError(400, '演示模式不支持这个操作');
      case 'addMessageReaction':
      case 'removeMessageReaction':
        _react(chatId, params.i('message_id'), params.o('reaction_type')!, by: type == 'addMessageReaction' ? 1 : -1);
        return ok;
      case 'getMessageAvailableReactions':
        Json reaction(String e) => {
          '@type': 'availableReaction',
          'type': {'@type': 'reactionTypeEmoji', 'emoji': e},
          'needs_premium': false,
        };
        return {
          '@type': 'availableReactions',
          'top_reactions': [
            // 科技日报 takes Stars.
            if (chatId == -1030)
              {
                '@type': 'availableReaction',
                'type': {'@type': 'reactionTypePaid'},
                'needs_premium': false,
              },
            for (final e in const ['👍', '❤️', '🔥', '🎉', '😁', '😢', '🤔', '👏']) reaction(e),
          ],
          'recent_reactions': const <dynamic>[],
          'popular_reactions': [
            for (final e in const [
              '😍',
              '🤣',
              '🙏',
              '👌',
              '🥰',
              '😱',
              '🤯',
              '💯',
              '⚡',
              '🏆',
              '💔',
              '😐',
              '🍓',
              '🍾',
              '😈',
              '😴',
              '😭',
              '🤓',
              '👻',
              '👀',
              '🙈',
              '😇',
              '🤝',
              '🤗',
              '🫡',
              '💅',
              '🤪',
              '🗿',
              '🆒',
              '🦄',
              '😘',
              '😎',
              '👾',
              '🤷',
              '😡',
            ])
              reaction(e),
          ],
          'allow_custom_emoji': false,
          'are_tags': false,
          'unavailability_reason': null,
        };
      case 'getStarTransactions':
        return {
          '@type': 'starTransactions',
          'star_amount': {'@type': 'starAmount', 'star_count': _stars, 'nanostar_count': 0},
          'transactions': const <dynamic>[],
          'next_offset': '',
        };
      case 'addPendingPaidMessageReaction':
        if (params.i('star_count') > _stars) throw TdError(400, 'BALANCE_TOO_LOW');
        _stars -= params.i('star_count');
        _react(chatId, params.i('message_id'), {'@type': 'reactionTypePaid'}, by: params.i('star_count'));
        return ok;
      case 'getAvailableGifts':
        return {
          '@type': 'availableGifts',
          'gifts': [
            for (final g in _starGifts) {'@type': 'availableGift', 'gift': g, 'resale_count': 0, 'min_resale_star_count': 0, 'title': ''},
          ],
        };
      case 'sendGift':
        final gift = _starGifts.firstWhere((g) => g.i('id') == params.i('gift_id'));
        if (gift.i('star_count') > _stars) throw TdError(400, 'BALANCE_TOO_LOW');
        _stars -= gift.i('star_count');
        return ok;
      case 'getMapThumbnailFile':
        throw TdError(400, '演示模式没有地图');
      case 'editMessageLiveLocation':
        final m = _find(chatId, params.i('message_id')) ?? (throw TdError(400, 'Message not found'));
        final live = m.o('content')!.o('location')!;
        if (params.o('location') == null) {
          live['live_period'] = (_now - m.i('date')).clamp(1, 1 << 30);
        } else {
          live['location'] = params.o('location')!.o('location');
        }
        Timer.run(() => client.emit({'@type': 'updateMessageContent', 'chat_id': chatId, 'message_id': m.i('id'), 'new_content': Json.of(m.o('content')!)}));
        return m;
      case 'setPollAnswer':
        final m = _find(chatId, params.i('message_id'));
        final poll = m?.o('content')?.o('poll');
        if (poll == null) return ok;
        final chosen = params.li('option_ids');
        final options = poll.l('options');
        for (final (i, o) in options.indexed) {
          final was = o.b('is_chosen'), now = chosen.contains(i);
          o['is_chosen'] = now;
          o['voter_count'] = o.i('voter_count') + (now ? 1 : 0) - (was ? 1 : 0);
        }
        final total = options.fold<int>(0, (n, o) => n + o.i('voter_count'));
        poll['total_voter_count'] = total;
        for (final o in options) {
          o['vote_percentage'] = total == 0 ? 0 : (o.i('voter_count') * 100 / total).round();
        }
        Timer.run(() => client.emit({'@type': 'updateMessageContent', 'chat_id': chatId, 'message_id': m!.i('id'), 'new_content': Json.of(m.o('content')!)}));
        return ok;
      case 'stopPoll':
        final m = _find(chatId, params.i('message_id'));
        m?.o('content')?.o('poll')?['is_closed'] = true;
        if (m != null) {
          Timer.run(() => client.emit({'@type': 'updateMessageContent', 'chat_id': chatId, 'message_id': m.i('id'), 'new_content': Json.of(m.o('content')!)}));
        }
        return ok;
      case 'translateMessageText':
        final c = _find(chatId, params.i('message_id'))?.o('content');
        final text = c?.o('text')?.s('text') ?? c?.o('caption')?.s('text') ?? '';
        return _text('[${params.s('to_language_code')}] $text');
      case 'getChatScheduledMessages':
        final list = _scheduled[chatId] ?? const <Json>[];
        return {
          '@type': 'messages',
          'total_count': list.length,
          'messages': [for (final m in list) Json.of(m)],
        };
      case 'editMessageSchedulingState':
        final list = _scheduled[chatId] ?? <Json>[];
        final m = list.where((m) => m.i('id') == params.i('message_id')).firstOrNull ?? (throw TdError(400, 'Message not found'));
        if (params.o('scheduling_state') != null) {
          m['scheduling_state'] = params.o('scheduling_state');
          return ok;
        }
        // Now: out of the scheduled ones, into the chat.
        list.remove(m);
        final sent = Json.of(m)
          ..remove('scheduling_state')
          ..['id'] = _nextId += 1 << 20
          ..['date'] = _now;
        (_messages[chatId] ??= []).insert(0, sent);
        Timer.run(() {
          client.emit({
            '@type': 'updateDeleteMessages',
            'chat_id': chatId,
            'message_ids': [m.i('id')],
            'is_permanent': true,
            'from_cache': false,
          });
          client.emit({'@type': 'updateNewMessage', 'message': sent});
          client.emit({'@type': 'updateChatLastMessage', 'chat_id': chatId, 'last_message': sent, 'positions': const <dynamic>[]});
          if (list.isEmpty) client.emit({'@type': 'updateChatHasScheduledMessages', 'chat_id': chatId, 'has_scheduled_messages': false});
        });
        return ok;
      case 'getChatFolder':
        return Json.of(_folderDefs[params.i('chat_folder_id')] ?? (throw TdError(400, 'Chat folder not found')));
      case 'createChatFolder':
        final id = (_folderDefs.keys.fold<int>(0, (a, b) => a > b ? a : b)) + 1;
        _folderDefs[id] = Json.of(params.o('folder')!);
        _folderOrder.add(id);
        Timer.run(() => client.emit(_foldersUpdate()));
        return _folderInfo(id);
      case 'editChatFolder':
        final id = params.i('chat_folder_id');
        _folderDefs[id] = Json.of(params.o('folder')!);
        Timer.run(() => client.emit(_foldersUpdate()));
        return _folderInfo(id);
      case 'deleteChatFolder':
        _folderDefs.remove(params.i('chat_folder_id'));
        _folderOrder.remove(params.i('chat_folder_id'));
        Timer.run(() => client.emit(_foldersUpdate()));
        return ok;
      case 'reorderChatFolders':
        _folderOrder
          ..clear()
          ..addAll(params.li('chat_folder_ids'));
        _mainFolderPosition = params.i('main_chat_list_position');
        Timer.run(() => client.emit(_foldersUpdate()));
        return ok;
      case 'getRecommendedChatFolders':
        final hasUnread = _folderDefs.values.any((f) => f.b('exclude_read'));
        return {
          '@type': 'recommendedChatFolders',
          'chat_folders': [
            if (!hasUnread) {'@type': 'recommendedChatFolder', 'folder': _chatFolder('未读', includeAll: true, excludeRead: true), 'description': '有未读消息的聊天'},
          ],
        };
      case 'loadActiveStories':
        if (_storiesLoaded) throw TdError(404, 'Not Found');
        _storiesLoaded = true;
        Timer.run(() {
          for (final chat in _stories.keys) {
            client.emit({'@type': 'updateChatActiveStories', 'active_stories': _activeStories(chat)});
          }
        });
        return ok;
      case 'getStory':
        return Json.of(_storyById(params.i('story_poster_chat_id'), params.i('story_id')) ?? (throw TdError(404, 'Story not found')));
      case 'openStory':
        final poster = params.i('story_poster_chat_id');
        if (params.i('story_id') > (_storiesRead[poster] ?? 0)) _storiesRead[poster] = params.i('story_id');
        Timer.run(() => client.emit({'@type': 'updateChatActiveStories', 'active_stories': _activeStories(poster)}));
        return ok;
      case 'setStoryReaction':
        _storyById(params.i('story_poster_chat_id'), params.i('story_id'))?['chosen_reaction_type'] = params['reaction_type'];
        return ok;
      case 'canPostStory':
        return {'@type': 'canPostStoryResultOk', 'story_count': 3};
      case 'postStory':
        final mine = (_stories[1001] ??= []);
        final content = params.o('content')!;
        final path = content.o(content.type == 'inputStoryContentVideo' ? 'video' : 'photo')?.s('path') ?? '';
        final story = _storyJson(1001, mine.length + 1, path, params.o('caption')?.s('text') ?? '', 0, mine: true);
        mine.add(story);
        Timer.run(() {
          client.emit({'@type': 'updateStory', 'story': Json.of(story)});
          client.emit({'@type': 'updateChatActiveStories', 'active_stories': _activeStories(1001)});
        });
        return story;
      case 'deleteStory':
        final poster = params.i('story_poster_chat_id');
        _stories[poster]?.removeWhere((s) => s.i('id') == params.i('story_id'));
        Timer.run(() {
          client.emit({'@type': 'updateStoryDeleted', 'story_poster_chat_id': poster, 'story_id': params.i('story_id')});
          client.emit({'@type': 'updateChatActiveStories', 'active_stories': _activeStories(poster)});
        });
        return ok;
      case 'getStoryInteractions':
        return {
          '@type': 'storyInteractions',
          'total_count': 2,
          'total_forward_count': 0,
          'total_reaction_count': 1,
          'interactions': [
            for (final (who, reaction) in [(2, '❤️'), (3, null)])
              {
                '@type': 'storyInteraction',
                'actor_id': {'@type': 'messageSenderUser', 'user_id': who},
                'interaction_date': _now - who * 600,
                'type': {
                  '@type': 'storyInteractionTypeView',
                  'chosen_reaction_type': reaction == null ? null : {'@type': 'reactionTypeEmoji', 'emoji': reaction},
                },
              },
          ],
          'next_offset': '',
        };
      case 'getChatJoinRequests':
        return {
          '@type': 'chatJoinRequests',
          'total_count': _joinRequests.length,
          'requests': [for (final r in _joinRequests) Json.of(r)],
        };
      case 'processChatJoinRequest':
      case 'processChatJoinRequests':
        _joinRequests.removeWhere((r) => type == 'processChatJoinRequests' || r.i('user_id') == params.i('user_id'));
        _chats[chatId]?['pending_join_requests'] = _pendingJoin();
        Timer.run(() => client.emit({'@type': 'updateChatPendingJoinRequests', 'chat_id': chatId, 'pending_join_requests': _pendingJoin()}));
        return ok;
      case 'getChatInviteLinks':
        final links = [
          for (final l in _inviteLinks)
            if (l.b('is_revoked') == params.b('is_revoked')) Json.of(l),
        ];
        return {'@type': 'chatInviteLinks', 'total_count': links.length, 'invite_links': links};
      case 'createChatInviteLink':
        final link = _inviteLink('https://t.me/+Demo${_nextId += 1}', name: params.s('name'))
          ..['expiration_date'] = params.i('expiration_date')
          ..['member_limit'] = params.i('member_limit')
          ..['creates_join_request'] = params.b('creates_join_request');
        _inviteLinks.add(link);
        return Json.of(link);
      case 'editChatInviteLink':
        final link = _inviteLinks.firstWhere((l) => l.s('invite_link') == params.s('invite_link'));
        for (final k in ['name', 'expiration_date', 'member_limit', 'creates_join_request']) {
          link[k] = params[k];
        }
        link['edit_date'] = _now;
        return Json.of(link);
      case 'revokeChatInviteLink':
        final link = _inviteLinks.firstWhere((l) => l.s('invite_link') == params.s('invite_link'))..['is_revoked'] = true;
        return {
          '@type': 'chatInviteLinks',
          'total_count': 1,
          'invite_links': [Json.of(link)],
        };
      case 'deleteRevokedChatInviteLink':
        _inviteLinks.removeWhere((l) => l.b('is_revoked') && l.s('invite_link') == params.s('invite_link'));
        return ok;
      case 'deleteAllRevokedChatInviteLinks':
        _inviteLinks.removeWhere((l) => l.b('is_revoked'));
        return ok;
      case 'getChatInviteLinkMembers':
        return {
          '@type': 'chatInviteLinkMembers',
          'total_count': 2,
          'members': [
            for (final id in [3, 4])
              {
                '@type': 'chatInviteLinkMember',
                'user_id': id,
                'joined_chat_date': _now - id * 5000,
                'via_chat_folder_invite_link': false,
                'approver_user_id': 0,
              },
          ],
        };
      case 'getChatEventLog':
        if (params.i('from_event_id') != 0) return {'@type': 'chatEvents', 'events': const <dynamic>[]};
        Json event(int id, int ago, int who, Json action) => {
          '@type': 'chatEvent',
          'id': '$id',
          'date': _now - ago,
          'member_id': {'@type': 'messageSenderUser', 'user_id': who},
          'action': action,
        };
        return {
          '@type': 'chatEvents',
          'events': [
            event(5, 600, 4, {'@type': 'chatEventMemberJoinedByInviteLink', 'invite_link': _inviteLinks.first, 'via_chat_folder_invite_link': false}),
            event(4, 3000, 3, {'@type': 'chatEventMessagePinned', 'message': _messages[-1031]!.last}),
            event(3, 9000, 3, {'@type': 'chatEventSlowModeDelayChanged', 'old_slow_mode_delay': 0, 'new_slow_mode_delay': 30}),
            event(2, 20000, _me, {'@type': 'chatEventTitleChanged', 'old_title': 'Flutter 交流群', 'new_title': 'Flutter 中文交流群'}),
            event(1, 40000, 6, {'@type': 'chatEventMemberLeft'}),
          ],
        };
      case 'markChecklistTasksAsDone':
        final list = _messages[chatId] ?? const <Json>[];
        final m = list.where((m) => m.i('id') == params.i('message_id')).firstOrNull;
        final tasks = m?.o('content')?.o('list')?.l('tasks');
        if (m == null || tasks == null) return ok;
        for (final t in tasks) {
          if (params.li('marked_as_done_task_ids').contains(t.i('id'))) t['completion_date'] = _now;
          if (params.li('marked_as_not_done_task_ids').contains(t.i('id'))) t['completion_date'] = 0;
        }
        Timer.run(() => client.emit({'@type': 'updateMessageContent', 'chat_id': chatId, 'message_id': m.i('id'), 'new_content': Json.of(m.o('content')!)}));
        return ok;
      // ---- Mini Apps: the coffee shop's page, in the temporary folder ----
      case 'openWebApp':
        return {'@type': 'webAppInfo', 'launch_id': '${++_launches}', 'url': _webAppUrl('inline')};
      case 'getWebAppUrl':
        return _webAppUrl(params.s('url').contains('order') ? 'keyboard' : 'menu');
      case 'getMainWebApp':
        return {
          '@type': 'mainWebApp',
          'url': _webAppUrl('main'),
          'mode': {'@type': 'webAppOpenModeFullSize'},
        };
      case 'searchWebApp':
        return {
          '@type': 'foundWebApp',
          'web_app': {'@type': 'webApp', 'short_name': params.s('web_app_short_name'), 'title': '咖啡小馆菜单', 'description': ''},
          'request_write_access': false,
          'skip_confirmation': false,
        };
      case 'getWebAppLinkUrl':
        return _webAppUrl('link');
      case 'getInternalLinkType':
        final link = Uri.tryParse(params.s('link'));
        final seg = link?.pathSegments ?? const <String>[];
        if (link == null || link.host != 't.me' || seg.isEmpty || seg.first != 'coffee_shop_bot') throw TdError(404, 'Not Found');
        if (seg.length == 2) {
          return {
            '@type': 'internalLinkTypeWebApp',
            'bot_username': seg.first,
            'web_app_short_name': seg[1],
            'start_parameter': link.queryParameters['startapp'] ?? '',
            'mode': {'@type': 'webAppOpenModeFullSize'},
          };
        }
        if (link.queryParameters.containsKey('startapp')) {
          return {'@type': 'internalLinkTypeMainWebApp', 'bot_username': seg.first, 'start_parameter': link.queryParameters['startapp'], 'mode': null};
        }
        return {'@type': 'internalLinkTypePublicChat', 'chat_username': seg.first, 'draft_text': '', 'open_profile': false};
      case 'sendWebAppData':
        final bot = params.i('bot_user_id');
        final chat = 1000 + bot;
        final sent = _message(chat, _me, {'@type': 'messageWebAppDataSent', 'button_text': params.s('button_text')}, out: true);
        final reply = _message(chat, bot, _msgText('收到订单：${_order(params.s('data'))}，稍等片刻 ☕'));
        (_messages[chat] ??= []).insertAll(0, [reply, sent]);
        Timer.run(() {
          client.emit({'@type': 'updateNewMessage', 'message': sent});
          client.emit({'@type': 'updateNewMessage', 'message': reply});
          client.emit({'@type': 'updateChatLastMessage', 'chat_id': chat, 'last_message': reply, 'positions': const <dynamic>[]});
        });
        return ok;
      case 'getPaymentForm' when _isBeans(params.o('input_invoice')):
        return _beansForm();
      case 'validateOrderInfo':
        final order = params.o('order_info') ?? const <String, dynamic>{};
        if ((order.o('shipping_address')?.s('postal_code') ?? '').length != 6) throw TdError(400, 'ADDRESS_POSTCODE_INVALID');
        if (params.b('allow_save')) _savedOrder = order;
        _lastOrder = order;
        return {
          '@type': 'validatedOrderInfo',
          'order_info_id': 'demo-order-${_now % 1000}',
          'shipping_options': [
            {
              '@type': 'shippingOption',
              'id': 'standard',
              'title': '普通快递',
              'price_parts': [
                {'@type': 'labeledPricePart', 'label': '运费', 'amount': 800},
              ],
            },
            {
              '@type': 'shippingOption',
              'id': 'express',
              'title': '顺丰次日达',
              'price_parts': [
                {'@type': 'labeledPricePart', 'label': '运费（次日达）', 'amount': 1800},
              ],
            },
          ],
        };
      case 'getTemporaryPasswordState':
        return {'@type': 'temporaryPasswordState', 'has_password': _temporaryPassword, 'valid_for': _temporaryPassword ? 1800 : 0};
      case 'createTemporaryPassword':
        _checkDemoPassword(params.s('password'));
        _temporaryPassword = true;
        return ok;
      case 'sendPaymentForm' when _isBeans(params.o('input_invoice')):
        return _payBeans(params);
      case 'getPaymentReceipt':
        final r = _receipts[params.i('message_id')];
        if (r == null) throw TdError(400, 'RECEIPT_EMPTY');
        return r;
      case 'getCountries':
        return {
          '@type': 'countries',
          'countries': [
            for (final (code, name, flag) in [('CN', '中国', '🇨🇳'), ('HK', '中国香港', '🇭🇰'), ('JP', '日本', '🇯🇵'), ('SG', '新加坡', '🇸🇬'), ('US', '美国', '🇺🇸')])
              {
                '@type': 'countryInfo',
                'country_code': code,
                'name': name,
                'english_name': name,
                'flag_emoji': flag,
                'is_hidden': false,
                'calling_codes': const <String>[],
              },
          ],
        };
      case 'getPaymentForm':
        return {
          '@type': 'paymentForm',
          'id': '7001',
          'type': {'@type': 'paymentFormTypeStars', 'star_count': 25},
          'seller_bot_user_id': 10,
          'product_info': {'@type': 'productInfo', 'title': '燕麦拿铁', 'description': _text('大杯 · 少冰')},
        };
      case 'sendPaymentForm':
        if (_stars < 25) throw TdError(400, 'BALANCE_TOO_LOW');
        _stars -= 25;
        return {'@type': 'paymentResult', 'success': true, 'verification_url': ''};
      case 'canBotSendMessages':
        if (!_botsMayWrite.contains(params.i('bot_user_id'))) throw TdError(400, 'BOT_NOT_ALLOWED');
        return ok;
      case 'allowBotToSendMessages':
        _botsMayWrite.add(params.i('bot_user_id'));
        return ok;
      case 'sendWebAppCustomRequest':
        return {
          '@type': 'customRequestResult',
          'result': jsonEncode({'method': params.s('method'), 'ok': true}),
        };
      case 'getAttachmentMenuBot':
        return {'@type': 'attachmentMenuBot', 'bot_user_id': params.i('bot_user_id'), 'is_added': true, 'name': '咖啡小馆', 'show_in_attachment_menu': true};
      default:
        return ok;
    }
  }

  // ---- Saved Messages by source ----

  /// My Notes' topic; the others are numbered by the chat saved from.
  static const _myNotes = 777;
  final Set<int> _pinnedSaved = {};

  Json _savedIn(int topicId) => {
    'topic_id': {'@type': 'messageTopicSavedMessages', 'saved_messages_topic_id': topicId},
  };

  Json? _savedTopic(int id) {
    final messages = (_messages[1001] ?? const <Json>[]).where((m) => m.o('topic_id')?.i('saved_messages_topic_id') == id).toList();
    if (messages.isEmpty) return null;
    final last = messages.first;
    return {
      '@type': 'savedMessagesTopic',
      'id': id,
      'type': id == _myNotes ? {'@type': 'savedMessagesTopicTypeMyNotes'} : {'@type': 'savedMessagesTopicTypeSavedFromChat', 'chat_id': id},
      'is_pinned': _pinnedSaved.contains(id),
      'order': '${(_pinnedSaved.contains(id) ? 1 << 40 : 0) + last.i('date')}',
      'last_message': last,
    };
  }

  Set<int> get _savedTopicIds => {for (final m in _messages[1001] ?? const <Json>[]) ?m.o('topic_id')?.i('saved_messages_topic_id')};

  void _emitSavedTopic(int id) {
    final topic =
        _savedTopic(id) ??
        {
          '@type': 'savedMessagesTopic',
          'id': id,
          'order': '0',
          'type': {'@type': 'savedMessagesTopicTypeMyNotes'},
        };
    Timer.run(() => client.emit({'@type': 'updateSavedMessagesTopic', 'topic': topic}));
  }

  // ---- Settings, profiles and folders ----

  late final _more = DemoMore(
    emit: client.emit,
    me: _me,
    now: _now,
    chats: _chats,
    messages: _messages,
    sessions: _sessions,
    folders: _folderDefs,
    sticker: _customEmoji,
    addFolder: (name, chatIds) {
      final id = (_folderDefs.keys.fold<int>(0, (a, b) => a > b ? a : b)) + 1;
      _folderDefs[id] = _chatFolder(name, chats: chatIds);
      _folderOrder.add(id);
      Timer.run(() => client.emit(_foldersUpdate()));
      return id;
    },
  );

  // ---- Premium tools ----

  late final _business = DemoBusiness(client.emit, _now)..seed();

  // ---- Voice chats ----

  late final _groupCalls = DemoGroupCalls(client.emit, _me);

  // ---- Card payments ----

  bool _temporaryPassword = false;
  Json? _savedOrder;
  Json? _lastOrder;
  final List<Json> _savedCards = [];
  final Map<int, Json> _receipts = {};

  bool _isBeans(Json? invoice) =>
      invoice?.type == 'inputInvoiceMessage' &&
      (_messages[invoice!.i('chat_id')] ?? const <Json>[]).any((m) => m.i('id') == invoice.i('message_id') && m.o('content')?.type == 'messageInvoice');

  Json get _beansInvoice => {
    '@type': 'invoice',
    'currency': 'CNY',
    'price_parts': [
      {'@type': 'labeledPricePart', 'label': '咖啡豆 250g', 'amount': 8800},
    ],
    'max_tip_amount': 2000,
    'suggested_tip_amounts': [500, 1000, 1500],
    'terms_of_service_url': 'https://coffee.demo/terms',
    'is_test': true,
    'need_name': true,
    'need_phone_number': true,
    'need_shipping_address': true,
    'is_flexible': true,
  };

  Json _beansForm() => {
    '@type': 'paymentForm',
    'id': '7002',
    'type': {
      '@type': 'paymentFormTypeRegular',
      'invoice': _beansInvoice,
      'payment_provider_user_id': 11,
      'payment_provider': {
        '@type': 'paymentProviderStripe',
        'publishable_key': 'pk_test_demo',
        'need_country': false,
        'need_postal_code': false,
        'need_cardholder_name': false,
      },
      'additional_payment_options': const <Json>[],
      if (_savedOrder != null) 'saved_order_info': _savedOrder,
      'saved_credentials': [for (final c in _savedCards) Map<String, dynamic>.from(c)],
      'can_save_credentials': _password.isNotEmpty,
      'need_password': _password.isEmpty,
    },
    'seller_bot_user_id': 10,
    'product_info': {'@type': 'productInfo', 'title': '咖啡豆 · 耶加雪菲 250g', 'description': _text('浅烘，花香和柑橘味。下单后 2 天内发货。')},
  };

  Json _payBeans(Json params) {
    final credentials = params.o('credentials') ?? const <String, dynamic>{};
    String title;
    if (credentials.type == 'inputCredentialsSaved') {
      if (!_temporaryPassword) throw TdError(400, 'TMP_PASSWORD_INVALID');
      title = _savedCards
          .firstWhere((c) => c.s('id') == credentials.s('saved_credentials_id'), orElse: () => throw TdError(400, 'CREDENTIALS_INVALID'))
          .s('title');
    } else {
      final data = jsonDecode(credentials.s('data')) as Map;
      final last4 = '${data['id']}'.split('_').last;
      title = 'Visa *$last4';
      if (credentials.b('allow_save') && _savedCards.every((c) => c.s('title') != title)) {
        _savedCards.add({'@type': 'savedCredentials', 'id': 'card-${_savedCards.length + 1}', 'title': title});
      }
    }
    final shipping = [
      if (params.s('shipping_option_id') == 'standard')
        {
          '@type': 'shippingOption',
          'id': 'standard',
          'title': '普通快递',
          'price_parts': [
            {'@type': 'labeledPricePart', 'label': '运费', 'amount': 800},
          ],
        }
      else if (params.s('shipping_option_id') == 'express')
        {
          '@type': 'shippingOption',
          'id': 'express',
          'title': '顺丰次日达',
          'price_parts': [
            {'@type': 'labeledPricePart', 'label': '运费（次日达）', 'amount': 1800},
          ],
        },
    ];
    final tip = params.i('tip_amount');
    final total = 8800 + (shipping.isEmpty ? 0 : priceTotal(shipping.first.l('price_parts'))) + tip;
    final invoice = (_messages[1010] ?? const <Json>[]).firstWhere((m) => m.o('content')?.type == 'messageInvoice');
    final paid = _message(1010, _me, {
      '@type': 'messagePaymentSuccessful',
      'invoice_chat_id': 1010,
      'invoice_message_id': invoice.i('id'),
      'currency': 'CNY',
      'total_amount': total,
      'invoice_name': '',
    }, out: true);
    _receipts[paid.i('id')] = {
      '@type': 'paymentReceipt',
      'product_info': _beansForm()['product_info'],
      'date': _now,
      'seller_bot_user_id': 10,
      'type': {
        '@type': 'paymentReceiptTypeRegular',
        'payment_provider_user_id': 11,
        'invoice': _beansInvoice,
        if (_lastOrder != null) 'order_info': _lastOrder,
        if (shipping.isNotEmpty) 'shipping_option': shipping.first,
        'credentials_title': title,
        'tip_amount': tip,
      },
    };
    (_messages[1010] ??= []).insert(0, paid);
    final content = Map<String, dynamic>.from(invoice.o('content')!)..['receipt_message_id'] = paid.i('id');
    invoice['content'] = content;
    Timer.run(() {
      client.emit({'@type': 'updateMessageContent', 'chat_id': 1010, 'message_id': invoice.i('id'), 'new_content': content});
      client.emit({'@type': 'updateNewMessage', 'message': paid});
      client.emit({'@type': 'updateChatLastMessage', 'chat_id': 1010, 'last_message': paid, 'positions': const <dynamic>[]});
    });
    return {'@type': 'paymentResult', 'success': true, 'verification_url': ''};
  }

  // ---- Mini Apps ----

  int _launches = 0;
  final Set<int> _botsMayWrite = {};

  Json get _coffeeKeyboard {
    Json button(String text, [Json? type]) => {
      '@type': 'keyboardButton',
      'text': text,
      'type': type ?? {'@type': 'keyboardButtonTypeText'},
    };
    return {
      '@type': 'replyMarkupShowKeyboard',
      'rows': [
        [button('今日推荐'), button('营业时间')],
        [
          button('📍 发送位置', {'@type': 'keyboardButtonTypeRequestLocation'}),
          button('🛒 下单', {'@type': 'keyboardButtonTypeWebApp', 'url': 'https://coffee.demo/order'}),
        ],
      ],
      'is_persistent': true,
      'resize_keyboard': true,
      'one_time': false,
      'is_personal': false,
      'input_field_placeholder': '想喝点什么？',
    };
  }

  /// What was ordered, from the page's data ({"items": [...]}).
  String _order(String data) {
    try {
      final items = (jsonDecode(data) as Map<String, dynamic>)['items'] as List;
      return items.join('、');
    } catch (_) {
      return data;
    }
  }

  /// The coffee shop's page, written out, opened as [mode] says (#mode=… for the page).
  Json _webAppUrl(String mode) {
    final dir = Directory('${Directory.systemTemp.path}/ccgram_demo_miniapp')..createSync(recursive: true);
    final file = File('${dir.path}/index.html')..writeAsStringSync(_coffeePage);
    return {'@type': 'webAppUrl', 'url': '${Uri.file(file.path)}#mode=$mode', 'require_same_origin': false};
  }

  static const _coffeePage = r'''<!doctype html>
<html lang="zh"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
<style>
:root{--bg:#fff;--text:#111;--section:#f2f2f2;--button:#07c160;--button-text:#fff;--hint:#888}
body{font-family:-apple-system,sans-serif;margin:0;padding:16px;background:var(--bg);color:var(--text)}
h2{margin:4px 0 12px}
.item{display:flex;justify-content:space-between;align-items:center;padding:14px;margin:10px 0;border-radius:12px;background:var(--section)}
button{border:0;border-radius:10px;padding:9px 14px;background:var(--button);color:var(--button-text);font-size:15px}
.row{display:flex;gap:8px;flex-wrap:wrap;margin:14px 0}
#log{font-size:12px;color:var(--hint);white-space:pre-wrap;margin-top:16px;word-break:break-all}
</style></head><body>
<h2>咖啡小馆</h2>
<div class="item"><span>燕麦拿铁 · ⭐25</span><button onclick="add('燕麦拿铁')">加入</button></div>
<div class="item"><span>美式 · ⭐18</span><button onclick="add('美式')">加入</button></div>
<div class="item"><span>可颂 · ⭐12</span><button onclick="add('可颂')">加入</button></div>
<div class="row">
<button onclick="post('web_app_open_popup',{title:'清空购物车',message:'确定把购物车清空吗？',buttons:[{id:'yes',type:'destructive',text:'清空'},{id:'no',type:'cancel'}]})">清空</button>
<button onclick="post('web_app_request_location',{})">附近门店</button>
<button onclick="post('web_app_trigger_haptic_feedback',{type:'impact',impact_style:'heavy'})">震一下</button>
<button onclick="post('web_app_setup_back_button',{is_visible:true})">显示返回</button>
<button onclick="post('web_app_open_link',{url:'https://telegram.org'})">打开网页</button>
</div>
<div id="log"></div>
<script>
var cart = [];
var mode = (location.hash.match(/mode=(\w+)/) || [])[1] || 'menu';
function post(t, d) { if (window.TelegramWebviewProxy) TelegramWebviewProxy.postEvent(t, JSON.stringify(d || {})); }
function log(s) { var l = document.getElementById('log'); l.textContent = s + '\n' + l.textContent; }
function button() {
  post('web_app_setup_main_button', {is_visible: cart.length > 0, is_active: true, text: (mode === 'keyboard' ? '发送订单' : '⭐ 付款') + '（' + cart.length + ' 件）'});
}
function add(n) { cart.push(n); button(); post('web_app_trigger_haptic_feedback', {type: 'selection_change'}); }
window.Telegram = {WebView: {receiveEvent: function (t, d) {
  log(t + ' ' + JSON.stringify(d || {}));
  if (t === 'theme_changed') {
    var p = d.theme_params, r = document.documentElement.style;
    r.setProperty('--bg', p.bg_color); r.setProperty('--text', p.text_color); r.setProperty('--section', p.secondary_bg_color);
    r.setProperty('--button', p.button_color); r.setProperty('--button-text', p.button_text_color); r.setProperty('--hint', p.hint_color);
  }
  if (t === 'main_button_pressed') {
    if (mode === 'keyboard') post('web_app_data_send', {data: JSON.stringify({items: cart})});
    else post('web_app_open_invoice', {slug: 'coffee'});
  }
  if (t === 'invoice_closed' && d.status === 'paid') { cart = []; button(); }
  if (t === 'popup_closed' && d.button_id === 'yes') { cart = []; button(); }
  if (t === 'back_button_pressed') post('web_app_setup_back_button', {is_visible: false});
}}};
document.querySelector('h2').textContent += mode === 'keyboard' ? ' · 下单' : '';
post('web_app_request_theme'); post('web_app_request_viewport'); post('web_app_ready');
</script></body></html>''';

  // ---- reactions, Stars ----

  int _stars = 120;

  Json? _find(int chatId, int messageId) => _messages[chatId]?.where((m) => m.i('id') == messageId).firstOrNull;

  /// Adds (by > 0) or takes back a reaction of the user's; for a paid one, [by] Stars.
  void _react(int chatId, int messageId, Json type, {required int by}) {
    final m = _find(chatId, messageId);
    if (m == null) return;
    final info = (m['interaction_info'] as Map<String, dynamic>?) ?? {'@type': 'messageInteractionInfo', 'view_count': 0, 'forward_count': 0};
    m['interaction_info'] = info;
    final reactions = (info['reactions'] as Map<String, dynamic>?) ?? {'@type': 'messageReactions', 'reactions': <dynamic>[], 'are_tags': false};
    info['reactions'] = reactions;
    final list = (reactions['reactions'] as List).cast<Map<String, dynamic>>();
    bool same(Json r) => r.o('type')?.type == type.type && r.o('type')?.s('emoji') == type.s('emoji');
    final r = list.where(same).firstOrNull;
    if (by > 0) {
      if (r == null) {
        list.add({'@type': 'messageReaction', 'type': type, 'total_count': by, 'is_chosen': true, 'recent_sender_ids': const <dynamic>[]});
      } else {
        r['total_count'] = r.i('total_count') + (r.b('is_chosen') && type.type != 'reactionTypePaid' ? 0 : by);
        r['is_chosen'] = true;
      }
    } else if (r != null) {
      r['total_count'] = r.i('total_count') - 1;
      r['is_chosen'] = false;
      if (r.i('total_count') <= 0) list.remove(r);
    }
    Timer.run(() => client.emit({'@type': 'updateMessageInteractionInfo', 'chat_id': chatId, 'message_id': messageId, 'interaction_info': Json.of(info)}));
  }

  /// Gifts for Stars; the second is a limited one, sold out.
  late final List<Json> _starGifts = [
    for (final (id, emoji, stars, limited) in [
      (501, '🧸', 15, false),
      (502, '💝', 15, false),
      (503, '🌹', 25, false),
      (504, '🎂', 50, false),
      (505, '💎', 100, true),
      (506, '🏆', 100, false),
    ])
      {
        '@type': 'gift',
        'id': '$id',
        'sticker': _demoSticker(9100, emoji),
        'star_count': stars,
        'default_sell_star_count': (stars * 0.85).round(),
        'upgrade_star_count': 0,
        'is_premium': false,
        'overall_limits': limited ? {'@type': 'giftPurchaseLimits', 'total_count': 5000, 'remaining_count': 0} : null,
      },
  ];

  // ---- stories ----

  bool _storiesLoaded = false;

  /// Who has stories up: 林晓彤 two (the second not seen yet), 科技日报 one.
  late final Map<int, List<Json>> _stories = {
    1002: [
      _storyJson(1002, 1, _storyPicture(1, 0xFF4A90D9, 0xFFF5A623), '山顶的日出', 10800),
      _storyJson(1002, 2, _storyPicture(2, 0xFF7ED321, 0xFF417505), '下山啦', 3600),
    ],
    -1030: [_storyJson(-1030, 1, _storyPicture(3, 0xFF9013FE, 0xFF4A4A4A), '本周科技要闻', 7200)],
  };
  final Map<int, int> _storiesRead = {1002: 1};

  Json? _storyById(int chat, int id) => _stories[chat]?.where((s) => s.i('id') == id).firstOrNull;

  Json _activeStories(int chat) => {
    '@type': 'chatActiveStories',
    'chat_id': chat,
    'list': chat == 1001 ? null : {'@type': 'storyListMain'},
    'order': chat == 1002 ? 30 : 20,
    'can_be_archived': chat > 0,
    'max_read_story_id': _storiesRead[chat] ?? 0,
    'stories': [
      for (final s in _stories[chat] ?? const <Json>[])
        {'@type': 'storyInfo', 'story_id': s.i('id'), 'date': s.i('date'), 'is_for_close_friends': false, 'is_live': false},
    ],
  };

  Json _storyJson(int chat, int id, String path, String caption, int ago, {bool mine = false}) => {
    '@type': 'story',
    'id': id,
    'poster_chat_id': chat,
    'poster_id': null,
    'date': _now - ago,
    'is_being_posted': false,
    'can_be_deleted': mine,
    'can_be_forwarded': true,
    'can_be_replied': !mine && chat > 0,
    'interaction_info': mine
        ? {
            '@type': 'storyInteractionInfo',
            'view_count': 2,
            'forward_count': 0,
            'reaction_count': 1,
            'recent_viewer_user_ids': const [2, 3],
          }
        : null,
    'chosen_reaction_type': null,
    'privacy_settings': {'@type': 'storyPrivacySettingsEveryone', 'except_user_ids': const <int>[]},
    'content': {
      '@type': 'storyContentPhoto',
      'photo': {
        '@type': 'photo',
        'has_stickers': false,
        'sizes': [
          {'@type': 'photoSize', 'type': 'x', 'photo': _localFile(path, _sizeOf(path)), 'width': 270, 'height': 480, 'progressive_sizes': const <int>[]},
        ],
      },
    },
    'areas': const <dynamic>[],
    'caption': _text(caption),
  };

  /// A picture for a demo story: two colours running into each other, made once.
  String _storyPicture(int n, int top, int bottom) {
    final file = File('${Directory.systemTemp.path}/ccgram_demo_story_$n.png');
    if (!file.existsSync()) {
      final picture = img.Image(width: 270, height: 480);
      int channel(int c, int shift, double t) => (((c >> shift) & 0xFF) * (1 - t) + ((bottom >> shift) & 0xFF) * t).round();
      for (var y = 0; y < 480; y++) {
        final t = y / 479;
        for (var x = 0; x < 270; x++) {
          picture.setPixelRgb(x, y, channel(top, 16, t), channel(top, 8, t), channel(top, 0, t));
        }
      }
      file.writeAsBytesSync(img.encodePng(picture));
    }
    return file.path;
  }

  // ---- scheduled messages ----

  final Map<int, List<Json>> _scheduled = {};

  // ---- folders ----

  Json _chatFolder(String name, {List<int> chats = const [], bool includeAll = false, bool channels = false, bool excludeRead = false}) => {
    '@type': 'chatFolder',
    'name': {'@type': 'chatFolderName', 'text': _text(name), 'animate_custom_emoji': false},
    'icon': null,
    'color_id': -1,
    'is_shareable': false,
    'pinned_chat_ids': const <int>[],
    'included_chat_ids': chats,
    'excluded_chat_ids': const <int>[],
    'exclude_muted': false,
    'exclude_read': excludeRead,
    'exclude_archived': false,
    'include_contacts': includeAll,
    'include_non_contacts': includeAll,
    'include_bots': includeAll,
    'include_groups': includeAll,
    'include_channels': includeAll || channels,
  };

  late final Map<int, Json> _folderDefs = {
    1: _chatFolder('朋友', chats: [1002, -20]),
    2: _chatFolder('频道', channels: true),
  };
  final List<int> _folderOrder = [1, 2];
  int _mainFolderPosition = 0;

  Json _folderInfo(int id) => {
    '@type': 'chatFolderInfo',
    'id': id,
    'name': _folderDefs[id]!['name'],
    'icon': {'@type': 'chatFolderIcon', 'name': 'Custom'},
    'color_id': -1,
    'is_shareable': false,
    'has_my_invite_links': false,
  };

  Json _foldersUpdate() => {
    '@type': 'updateChatFolders',
    'chat_folders': [for (final id in _folderOrder) _folderInfo(id)],
    'main_chat_list_position': _mainFolderPosition,
    'are_tags_enabled': false,
  };

  // ---- group admin: join requests, invite links ----

  late final List<Json> _joinRequests = [
    {'@type': 'chatJoinRequest', 'user_id': 7, 'date': _now - 1800, 'bio': '前端工程师，刚开始学 Flutter'},
    {'@type': 'chatJoinRequest', 'user_id': 6, 'date': _now - 7200, 'bio': ''},
  ];

  Json _pendingJoin() => {
    '@type': 'chatJoinRequestsInfo',
    'total_count': _joinRequests.length,
    'user_ids': [for (final r in _joinRequests) r.i('user_id')],
  };

  Json _inviteLink(String url, {String name = '', bool primary = false}) => {
    '@type': 'chatInviteLink',
    'invite_link': url,
    'name': name,
    'creator_user_id': _me,
    'date': _now - 86400,
    'edit_date': 0,
    'expiration_date': 0,
    'member_limit': 0,
    'member_count': primary ? 12 : 2,
    'expired_member_count': 0,
    'pending_join_request_count': 0,
    'creates_join_request': false,
    'is_primary': primary,
    'is_revoked': false,
  };

  late final List<Json> _inviteLinks = [_inviteLink('https://t.me/+FlutterCN', primary: true), _inviteLink('https://t.me/+FlutterMeetup', name: '线下活动')];

  // ---- calls ----

  int _nextCallId = 1;
  final Map<int, Json> _calls = {};

  void _callState(int id, Json state) {
    final call = _calls[id];
    if (call == null) return;
    call['state'] = state;
    client.emit({'@type': 'updateCall', 'call': Map<String, dynamic>.from(call)});
  }

  static const _demoReady = {
    '@type': 'callStateReady',
    'servers': <dynamic>[],
    'config': '{}',
    'encryption_key': '',
    'emojis': ['🐶', '🌙', '🍕', '🚀'],
    'allow_p2p': true,
    'custom_parameters': '',
  };

  /// The other side of a demo call: rings, picks up after a few seconds.
  void _answerDemoCall(int id) {
    Timer(const Duration(milliseconds: 900), () => _callState(id, {'@type': 'callStatePending', 'is_created': true, 'is_received': true}));
    Timer(const Duration(milliseconds: 3200), () {
      if (_calls[id]?.o('state')?.type == 'callStatePending') _callState(id, {'@type': 'callStateExchangingKeys'});
    });
    Timer(const Duration(milliseconds: 3900), () {
      if (_calls[id]?.o('state')?.type == 'callStateExchangingKeys') _callState(id, _demoReady);
    });
  }

  /// Sending `/call` in a private demo chat makes that person call a moment later.
  void _incomingDemoCall(int chatId) {
    final userId = _chats[chatId]?.o('type')?.i('user_id') ?? 0;
    if (userId == 0) return;
    Timer(const Duration(milliseconds: 1500), () {
      final id = _nextCallId++;
      _calls[id] = {'@type': 'call', 'id': id, 'user_id': userId, 'is_outgoing': false, 'is_video': false};
      _callState(id, {'@type': 'callStatePending', 'is_created': true, 'is_received': true});
    });
  }

  final Set<int> _burning = {};

  /// What Telegram offers when something is reported (ids are bytes, so base64).
  static const _reportOptions = [
    ('c3BhbQ==', '垃圾信息'),
    ('dmlvbGVuY2U=', '暴力'),
    ('cG9ybg==', '色情内容'),
    ('Y2hpbGQ=', '虐待儿童'),
    ('Y29weXJpZ2h0', '侵犯版权'),
    ('cGVyc29uYWw=', '泄露个人信息'),
    ('b3RoZXI=', '其他'),
  ];

  /// Self-destructing messages of [chatId] go a few seconds after it is opened: in the
  /// secret chat they are deleted, elsewhere their photo turns into an expired one.
  void _burnLater(int chatId) {
    final doomed = [
      for (final m in _messages[chatId] ?? const <Json>[])
        if (m.o('self_destruct_type') != null && !m.b('is_outgoing') && !m.o('content')!.type.startsWith('messageExpired')) m,
    ];
    if (doomed.isEmpty || !_burning.add(chatId)) return;
    Timer(const Duration(seconds: 6), () {
      _burning.remove(chatId);
      final ids = [for (final m in doomed) m.i('id')];
      if (_chats[chatId]?.o('type')?.type == 'chatTypeSecret') {
        _messages[chatId]?.removeWhere((m) => ids.contains(m.i('id')));
        client.emit({'@type': 'updateDeleteMessages', 'chat_id': chatId, 'message_ids': ids, 'is_permanent': true, 'from_cache': false});
        return;
      }
      for (final m in doomed) {
        m['content'] = {'@type': 'messageExpiredPhoto'};
        client.emit({'@type': 'updateMessageContent', 'chat_id': chatId, 'message_id': m.i('id'), 'new_content': m['content']});
      }
    });
  }

  static const _tellTales = {'viewMessages', 'sendChatAction', 'openMessageContent', 'setOption'};

  /// Sending `/del` or `/edit` in a demo chat makes the other side delete, or edit,
  /// their latest text message a moment later. For trying what happens then.
  static const _spamBotClear = 'Good news, no limits are currently applied to your account. You’re free as a bird!';
  static const _spamBotLimited =
      'Hello Susan!\n\nI’m very sorry that you had to contact me. Unfortunately, some actions can trigger a harsh response from our anti-spam '
      'systems. If you think your account was limited by mistake, you can submit a complaint to our moderators.\n\nWhile the account is limited, '
      'you will not be able to send messages to people who do not have your number in their phone contacts or add them to groups and channels. '
      'Of course, when people contact you first, you can always reply to them.';

  /// For a message sent into a comment thread: in it, and answering the post
  /// unless it answers something else.
  // ---- a group split into topics ----

  static const _forum = -1035, _general = 1;

  /// The topics of [_forum], by id: TDLib's `forumTopic` without its last message.
  final Map<int, Json> _topics = {};

  Json _emojiStatus(int id) => {
    '@type': 'emojiStatus',
    'type': {'@type': 'emojiStatusTypeCustomEmoji', 'custom_emoji_id': '$id'},
    'expiration_date': 0,
  };

  final Map<int, Json> _customEmojiStickers = {};

  /// A `messageEffect`: a reaction's, or for the Premium one a sticker's.
  Json _effect(int id) {
    final (emoji, premium) = DemoEmoji.effects[id]!;
    final path = DemoEmoji.effectFile(id);
    final file = _localFile(path, File(path).lengthSync());
    Json sticker(Json fullType) => {
      '@type': 'sticker',
      'id': '${9200000 + id}',
      'set_id': '9200',
      'width': 512,
      'height': 512,
      'emoji': emoji,
      'format': {'@type': 'stickerFormatTgs'},
      'full_type': fullType,
      'sticker': file,
    };
    return {
      '@type': 'messageEffect',
      'id': '$id',
      'emoji': emoji,
      'is_premium': premium,
      'type': premium
          ? {
              '@type': 'messageEffectTypePremiumSticker',
              'sticker': sticker({'@type': 'stickerFullTypeRegular', 'premium_animation': file}),
            }
          : {
              '@type': 'messageEffectTypeEmojiReaction',
              'select_animation': sticker({'@type': 'stickerFullTypeRegular'}),
              'effect_animation': sticker({'@type': 'stickerFullTypeRegular'}),
            },
    };
  }

  Json _customEmoji(int id) => _customEmojiStickers.putIfAbsent(id, () {
    final (path, format) = DemoEmoji.file(id);
    return {
      '@type': 'sticker',
      'id': '${9100000 + id}',
      'set_id': '9100',
      'width': 100,
      'height': 100,
      'emoji': DemoEmoji.plain[id],
      'format': {'@type': format},
      'full_type': {'@type': 'stickerFullTypeCustomEmoji', 'custom_emoji_id': '$id', 'needs_repainting': id == DemoEmoji.check},
      'sticker': _localFile(path, File(path).lengthSync()),
    };
  });

  /// A custom emoji standing in for the plain one at [offset] in a text.
  Json _emojiAt(int offset, int id) => _entity(offset, DemoEmoji.plain[id]!.length, 'textEntityTypeCustomEmoji', {'custom_emoji_id': '$id'});

  Json _inTopic(int id) => {
    'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': id},
  };

  int _topicIdOf(Json m) => m.o('topic_id')?.type == 'messageTopicForum' ? m.o('topic_id')!.i('forum_topic_id') : _general;

  Json _topicInfo(int id, String name, {required int creator, int color = 0x6FB9F0, int emoji = 0, int ago = 300000, bool closed = false}) => {
    '@type': 'forumTopicInfo',
    'chat_id': _forum,
    'forum_topic_id': id,
    'name': name,
    'icon': {'@type': 'forumTopicIcon', 'color': color, 'custom_emoji_id': '$emoji'},
    'creation_date': _now - ago,
    'creator_id': {'@type': 'messageSenderUser', 'user_id': creator},
    'is_general': id == _general,
    'is_outgoing': creator == _me,
    'is_closed': closed,
    'is_hidden': false,
    'is_name_implicit': false,
  };

  Json _topicState(Json info, {bool pinned = false, int unread = 0, int mentions = 0, bool muted = false}) => {
    '@type': 'forumTopic',
    'info': info,
    'order': '0',
    'is_pinned': pinned,
    'unread_count': unread,
    'last_read_inbox_message_id': 0,
    'last_read_outbox_message_id': 0,
    'unread_mention_count': mentions,
    'unread_reaction_count': 0,
    'unread_poll_vote_count': 0,
    'notification_settings': {'@type': 'chatNotificationSettings', 'use_default_mute_for': !muted, 'mute_for': muted ? 2147483647 : 0},
    'draft_message': null,
  };

  /// [t] with its last message, as TDLib hands one out.
  Json _topicJson(Json t) {
    final id = t.o('info')!.i('forum_topic_id');
    final last = (_messages[_forum] ?? const <Json>[]).where((m) => _topicIdOf(m) == id).firstOrNull;
    return {...t, 'last_message': last};
  }

  int _byTopicOrder(Json a, Json b) {
    if (a.b('is_pinned') != b.b('is_pinned')) return a.b('is_pinned') ? -1 : 1;
    return (b.o('last_message')?.i('date') ?? 0).compareTo(a.o('last_message')?.i('date') ?? 0);
  }

  void _emitTopic(Json t) => Timer.run(
    () => client.emit({
      '@type': 'updateForumTopic',
      'chat_id': _forum,
      'forum_topic_id': t.o('info')!.i('forum_topic_id'),
      for (final k in [
        'is_pinned',
        'last_read_inbox_message_id',
        'last_read_outbox_message_id',
        'unread_mention_count',
        'unread_reaction_count',
        'unread_poll_vote_count',
        'notification_settings',
        'draft_message',
      ])
        k: t[k],
    }),
  );

  /// A note in topic [id] that it was made, renamed, closed…, by this account.
  void _topicNote(int id, Json content) {
    final m = _message(_forum, _me, content, out: true, extra: _inTopic(id));
    _messages[_forum]!.insert(0, m);
    Timer.run(() {
      client.emit({'@type': 'updateNewMessage', 'message': m});
      client.emit({'@type': 'updateChatLastMessage', 'chat_id': _forum, 'last_message': m, 'positions': const <dynamic>[]});
    });
  }

  void _seedForum(void Function(Json) emit) {
    emit({
      '@type': 'updateSupergroup',
      'supergroup': {
        '@type': 'supergroup',
        'id': 35,
        'member_count': 5820,
        'is_channel': false,
        'is_forum': true,
        'status': {
          '@type': 'chatMemberStatusAdministrator',
          'rights': {
            '@type': 'chatAdministratorRights',
            'can_manage_topics': true,
            'can_delete_messages': true,
            'can_pin_messages': true,
            'can_invite_users': true,
          },
        },
      },
    });
    final general = _topicInfo(_general, 'General', creator: 3, ago: 900000);
    final news = _topicInfo(2, '公告', creator: 3, emoji: DemoEmoji.star, ago: 800000);
    final help = _topicInfo(3, '新手提问', creator: 4, color: 0x6FB9F0, ago: 700000);
    final plugins = _topicInfo(4, '插件推荐', creator: 2, color: 0xCB86DB, ago: 600000, closed: true);
    final chat = _topicInfo(5, '闲聊', creator: 3, color: 0x8EEE98, ago: 500000);
    final daily = _topicInfo(6, '每日打卡', creator: _me, color: 0xFFD67E, ago: 400000);
    _topics.addAll({
      _general: _topicState(general),
      2: _topicState(news, pinned: true),
      3: _topicState(help, unread: 2, mentions: 1),
      4: _topicState(plugins),
      5: _topicState(chat, unread: 2, muted: true),
      6: _topicState(daily),
    });
    Json created(Json info, int ago) => _message(
      _forum,
      info.o('creator_id')!.i('user_id'),
      {'@type': 'messageForumTopicCreated', 'name': info.s('name'), 'is_name_implicit': false, 'icon': info['icon']},
      ago: ago,
      out: info.b('is_outgoing'),
      extra: _inTopic(info.i('forum_topic_id')),
    );
    Json say(int topic, int who, String text, int ago, {List<Json> entities = const [], Json extra = const {}}) =>
        _message(_forum, who, _msgText(text, entities), ago: ago, out: who == _me, extra: {..._inTopic(topic), ...extra});
    // Each custom emoji covers the plain one it stands for.
    Json emoji(String text, int id) => _emojiAt(text.indexOf(DemoEmoji.plain[id]!), id);
    const welcome = '欢迎来到 Flutter 开发者社区 ⭐\n提问请到「新手提问」，分享插件请到「插件推荐」，闲聊去「闲聊」。';
    const router = '还有 go_router，路由写起来清爽很多 ✅';
    const day12 = 'Day 12：把设置页改成了分组列表 ✅';
    const party = '周五啦 ❤️ 晚上谁去吃火锅？';
    final messages = [
      _message(_forum, 3, {'@type': 'messageSupergroupChatCreate', 'title': 'Flutter 开发者社区'}, ago: 900000, extra: _inTopic(_general)),
      created(news, 800000),
      say(2, 3, welcome, 799000, entities: [emoji(welcome, DemoEmoji.star)], extra: {'is_pinned': true}),
      created(help, 700000),
      created(plugins, 600000),
      say(4, 2, '推荐 riverpod，状态管理很顺手', 590000),
      say(4, 4, router, 580000, entities: [emoji(router, DemoEmoji.check)]),
      _message(_forum, 2, {'@type': 'messageForumTopicIsClosedToggled', 'is_closed': true}, ago: 560000, extra: _inTopic(4)),
      created(chat, 500000),
      created(daily, 400000),
      say(6, _me, day12, 90000, entities: [emoji(day12, DemoEmoji.check)]),
      say(_general, 6, '大家好，新人报到 👋', 20000),
      say(_general, 3, '欢迎！发帖前先看看「公告」话题', 19000),
      say(3, 4, 'Xcode 26 打包时报 Module not found，有人遇到过吗？', 9000),
      say(3, 6, '我也遇到了，删掉 ios/Pods 重新 pod install 就好了', 8000),
      say(3, 3, '@ccgram_demo 你上次是怎么解决的？', 600, entities: [_entity(0, 12, 'textEntityTypeMention')], extra: {'contains_unread_mention': true}),
      say(
        5,
        3,
        party,
        3000,
        entities: [emoji(party, DemoEmoji.heart)],
        extra: {
          'interaction_info': {
            '@type': 'messageInteractionInfo',
            'view_count': 0,
            'reactions': {
              '@type': 'messageReactions',
              'reactions': [
                {
                  '@type': 'messageReaction',
                  'type': {'@type': 'reactionTypeCustomEmoji', 'custom_emoji_id': '${DemoEmoji.heart}'},
                  'total_count': 3,
                  'is_chosen': false,
                  'recent_sender_ids': <Json>[],
                },
                {
                  '@type': 'messageReaction',
                  'type': {'@type': 'reactionTypeEmoji', 'emoji': '👍'},
                  'total_count': 2,
                  'is_chosen': false,
                  'recent_sender_ids': <Json>[],
                },
              ],
              'are_tags': false,
              'paid_reactors': <Json>[],
              'can_get_added_reactions': false,
            },
          },
        },
      ),
      say(5, 2, '⚽', 2400, entities: [_emojiAt(0, DemoEmoji.ball)]),
    ]..sort((a, b) => a.i('date').compareTo(b.i('date')));
    _addChat(
      _forum,
      'Flutter 开发者社区',
      {'@type': 'chatTypeSupergroup', 'supergroup_id': 35, 'is_channel': false},
      messages,
      unread: 4,
      mentions: 1,
      order: _now - 600,
    );
    final c = _chats[_forum]!;
    c['view_as_topics'] = true;
    (c['permissions'] as Json)['can_create_topics'] = true;
    // Read up to where each topic's unread messages start.
    c['last_read_inbox_message_id'] = messages.firstWhere((m) => m.i('date') == _now - 9000).i('id') - 1;
    for (final t in _topics.values) {
      final id = t.o('info')!.i('forum_topic_id');
      final newestFirst = _messages[_forum]!.where((m) => _topicIdOf(m) == id).toList();
      final unread = t.i('unread_count');
      t['last_read_inbox_message_id'] = unread < newestFirst.length ? newestFirst[unread].i('id') : 0;
    }
  }

  Json _inThread(int chatId, Json params) {
    final topic = params.o('topic_id');
    // Saved Messages: what this account sends there goes to My Notes.
    if (chatId == 1001) return _savedIn(_myNotes);
    // A group with topics: the topic named, or General.
    if (chatId == _forum) return {'topic_id': topic ?? _inTopic(_general)['topic_id']};
    if (topic?.type != 'messageTopicThread') return const {};
    return {
      'topic_id': topic,
      if (params.o('reply_to') == null) 'reply_to': {'@type': 'messageReplyToMessage', 'chat_id': chatId, 'message_id': topic!.i('message_thread_id')},
    };
  }

  /// A comment sent: the post (and its copy in the discussion group) count one more.
  void _countComment(int chatId, Json params) {
    final starter = params.o('topic_id')?.i('message_thread_id') ?? 0;
    if (starter == 0) return;
    for (final MapEntry(key: post, value: (group, copy)) in _threads.entries) {
      if (group != chatId || copy != starter) continue;
      for (final (chat, id) in [(-1030, post), (group, copy)]) {
        final m = _messages[chat]?.firstWhere((m) => m.i('id') == id);
        final info = m?.o('interaction_info');
        final replies = info?.o('reply_info');
        if (info == null || replies == null) continue;
        replies['reply_count'] = replies.i('reply_count') + 1;
        final me = {'@type': 'messageSenderUser', 'user_id': _me};
        replies['recent_replier_ids'] = [me, ...replies.l('recent_replier_ids').where((r) => r.i('user_id') != _me)].take(3).toList();
        Timer.run(() => client.emit({'@type': 'updateMessageInteractionInfo', 'chat_id': chat, 'message_id': id, 'interaction_info': info}));
      }
    }
  }

  void _playOtherSide(int chatId, String command) {
    if (command == '/start' && chatId == 1008) {
      // @SpamBot's two usual answers, word for word; build with
      // --dart-define=CCGRAM_DEMO_SPAM_LIMITED=true for the limited one.
      Timer(const Duration(milliseconds: 900), () {
        final m = _message(chatId, 8, _msgText(kDemoSpamLimited ? _spamBotLimited : _spamBotClear), ago: 0);
        (_messages[chatId] ??= []).insert(0, m);
        client.emit({'@type': 'updateNewMessage', 'message': m});
        client.emit({'@type': 'updateChatLastMessage', 'chat_id': chatId, 'last_message': m, 'positions': const <dynamic>[]});
      });
      return;
    }
    if (command == '/call') {
      _incomingDemoCall(chatId);
      return;
    }
    if (command != '/del' && command != '/edit') return;
    Timer(const Duration(milliseconds: 900), () {
      final list = _messages[chatId] ?? const <Json>[];
      final target = list.where((m) => !m.b('is_outgoing') && m.o('content')?.type == 'messageText').firstOrNull;
      if (target == null) return;
      final id = target.i('id');
      if (command == '/del') {
        list.removeWhere((m) => m.i('id') == id);
        client.emit({
          '@type': 'updateDeleteMessages',
          'chat_id': chatId,
          'message_ids': [id],
          'is_permanent': true,
          'from_cache': false,
        });
        return;
      }
      final before = target.o('content')?.o('text')?.s('text') ?? '';
      final content = _msgText('$before（已修改）');
      // Replace rather than change in place: screens hold the old object, and real
      // TDLib never alters an object it has already handed out.
      list[list.indexOf(target)] = {...target, 'content': content, 'edit_date': _now};
      client.emit({'@type': 'updateMessageContent', 'chat_id': chatId, 'message_id': id, 'new_content': content});
      client.emit({'@type': 'updateMessageEdited', 'chat_id': chatId, 'message_id': id, 'edit_date': _now, 'reply_markup': null});
    });
  }

  Json _toContent(Json input) => switch (input.type) {
    'inputMessageText' => {'@type': 'messageText', 'text': input.o('text')},
    'inputMessageAnimation' => {
      '@type': 'messageAnimation',
      'animation': _gifByFile(input.o('animation')?.o('animation')?.i('id') ?? 0) ?? {'@type': 'animation', 'mime_type': 'video/mp4'},
      'caption': input.o('caption') ?? _text(''),
    },
    'inputMessageDocument' => {
      '@type': 'messageDocument',
      'document': {
        '@type': 'document',
        'file_name': _inputPath(input, 'document').split('/').last,
        'document': _localFile(_inputPath(input, 'document'), _sizeOf(_inputPath(input, 'document')), uploading: true),
      },
      'caption': input.o('caption'),
    },
    'inputMessagePhoto' => {
      '@type': 'messagePhoto',
      'photo': {
        '@type': 'photo',
        'sizes': [
          {
            '@type': 'photoSize',
            'type': 'x',
            'photo': _localFile(_inputPath(input, 'photo'), _sizeOf(_inputPath(input, 'photo')), uploading: true),
            'width': input.o('photo')?.i('width') ?? 0,
            'height': input.o('photo')?.i('height') ?? 0,
          },
        ],
      },
      'caption': input.o('caption'),
    },
    'inputMessageVideo' => {
      '@type': 'messageVideo',
      'video': {
        '@type': 'video',
        'duration': input.o('video')?.i('duration') ?? 0,
        'width': input.o('video')?.i('width') ?? 0,
        'height': input.o('video')?.i('height') ?? 0,
        'file_name': _inputPath(input, 'video').split('/').last,
        if (input.o('video')?.o('thumbnail') != null)
          'thumbnail': {
            '@type': 'thumbnail',
            'format': {'@type': 'thumbnailFormatJpeg'},
            'width': input.o('video')!.o('thumbnail')!.i('width'),
            'height': input.o('video')!.o('thumbnail')!.i('height'),
            'file': _localFile(input.o('video')!.o('thumbnail')!.o('thumbnail')?.s('path') ?? '', 20000),
          },
        'video': _localFile(_inputPath(input, 'video'), _sizeOf(_inputPath(input, 'video')), uploading: true),
      },
      'caption': input.o('caption'),
    },
    'inputMessageVideoNote' => {
      '@type': 'messageVideoNote',
      'video_note': {
        '@type': 'videoNote',
        'duration': input.o('video_note')?.i('duration') ?? 0,
        'length': input.o('video_note')?.i('length') ?? 384,
        'video': _localFile(_inputPath(input, 'video_note'), _sizeOf(_inputPath(input, 'video_note'))),
      },
      'is_viewed': false,
      'is_secret': false,
    },
    'inputMessageLocation' => {'@type': 'messageLocation', 'location': input.o('location')},
    'inputMessageLiveLocation' => {'@type': 'messageLiveLocation', 'location': input.o('location'), 'expires_in': input.o('location')?.i('live_period') ?? 0},
    'inputMessageContact' => {'@type': 'messageContact', 'contact': input.o('contact')},
    'inputMessageDice' => {
      '@type': 'messageDice',
      'initial_state': null,
      'final_state': null,
      'emoji': input.s('emoji'),
      'value': 1 + _now % 6,
      'success_animation_frame_number': 0,
    },
    'inputMessagePoll' => {
      '@type': 'messagePoll',
      'poll': {
        '@type': 'poll',
        'id': '${_nextId += 1}',
        'question': input.o('question'),
        'options': [
          for (final (i, o) in input.l('options').indexed)
            {'@type': 'pollOption', 'id': '$i', 'text': o.o('text'), 'voter_count': 0, 'vote_percentage': 0, 'is_chosen': false, 'is_being_chosen': false},
        ],
        'total_voter_count': 0,
        'is_anonymous': input.b('is_anonymous'),
        'allows_multiple_answers': input.b('allows_multiple_answers'),
        'allows_revoting': input.b('allows_revoting'),
        'can_see_results': true,
        'type': input.o('type')?.type == 'inputPollTypeQuiz'
            ? {'@type': 'pollTypeQuiz', 'correct_option_ids': input.o('type')!.li('correct_option_ids'), 'explanation': input.o('type')!.o('explanation')}
            : {'@type': 'pollTypeRegular'},
        'is_closed': false,
      },
    },
    _ => {'@type': 'messageText', 'text': _text('[演示模式] 已发送附件')},
  };

  static const _mediaInputs = {'inputMessageDocument', 'inputMessagePhoto', 'inputMessageVideo'};

  Json _pendingIfMedia(Json input) => _mediaInputs.contains(input.type)
      ? {
          'sending_state': {'@type': 'messageSendingStatePending', 'sending_id': 0},
        }
      : const {};

  /// Path of the local file inside e.g. `inputMessagePhoto.photo(inputPhoto).photo(inputFileLocal)`.
  String _inputPath(Json input, String key) => input.o(key)?.o(key)?.s('path') ?? '';

  int _sizeOf(String path) {
    try {
      return File(path).lengthSync();
    } catch (_) {
      return 1000;
    }
  }
}

/// A call engine that carries no sound: it reports "connected" a moment after it is
/// started, so the call screens can be tried in the demo.
class DemoCallEngine implements CallEngine {
  Timer? _timer;

  @override
  Future<List<String>> versions() async => const ['demo'];

  @override
  int get maxLayer => 92;

  @override
  bool get supportsVideo => true;

  bool _front = true;

  @override
  Future<bool> setVideo(bool enabled) async => enabled;

  @override
  Future<bool> switchCamera() async => _front = !_front;

  /// A flat colour stands in for the picture. With CCGRAM_DEMO_NATIVE_VIDEO the
  /// app's real native video view is used instead (black without a call engine),
  /// to check how the call screen behaves on top of it.
  @override
  Widget videoView({required bool remote, required bool local, required double pipTop}) {
    if (const bool.fromEnvironment('CCGRAM_DEMO_NATIVE_VIDEO')) return callVideoView(remote: remote, local: local, pipTop: pipTop, demo: true);
    Widget box(bool isRemote) => ColoredBox(
      color: isRemote ? const Color(0xFF3B6E57) : const Color(0xFF7A5C8E),
      child: Center(
        child: Text(isRemote ? '对方的画面' : (_front ? '前置摄像头' : '后置摄像头'), style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 13)),
      ),
    );
    if (!remote) return box(false);
    return Stack(
      fit: StackFit.expand,
      children: [
        box(true),
        if (local)
          Positioned(
            right: 16,
            top: pipTop,
            width: 104,
            height: 150,
            child: ClipRRect(borderRadius: BorderRadius.circular(14), child: box(false)),
          ),
      ],
    );
  }

  @override
  Future<bool> start({
    required Json ready,
    required bool isOutgoing,
    required bool isVideo,
    required bool camera,
    required void Function(Uint8List data) sendSignaling,
    required void Function(EngineState state) onState,
    required void Function(bool active) onRemoteVideo,
  }) async {
    _timer = Timer(const Duration(milliseconds: 1200), () {
      onState(EngineState.connected);
      // The other side of a demo video call turns its camera on shortly after.
      if (isVideo) Timer(const Duration(milliseconds: 1500), () => onRemoteVideo(true));
    });
    return camera;
  }

  @override
  void addSignaling(Uint8List data) {}

  @override
  void setMuted(bool muted) {}

  @override
  void setSpeaker(bool on) {}

  @override
  Future<void> stop() async => _timer?.cancel();
}
