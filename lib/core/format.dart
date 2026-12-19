import 'package:flutter/material.dart';

import '../td/td_json.dart';
import 'content_restrictions.dart';
import 'session.dart';
import '../l10n/l10n.dart';

// ---------- Senders, users, chats ----------

int senderIdOf(Json? sender) {
  if (sender == null) return 0;
  return sender.type == 'messageSenderUser' ? sender.i('user_id') : sender.i('chat_id');
}

String userDisplayName(Json? user) {
  if (user == null) return tr('未知用户');
  if (user.o('type')?.type == 'userTypeDeleted') return tr('已注销账号');
  final name = '${user.s('first_name')} ${user.s('last_name')}'.trim();
  return name.isEmpty ? tr('未命名') : name;
}

String? usernameOf(Json? obj) {
  final list = obj?.o('usernames')?['active_usernames'];
  if (list is List && list.isNotEmpty) return list.first as String;
  return null;
}

String senderName(Session s, Json? sender) {
  if (sender == null) return '';
  if (sender.type == 'messageSenderUser') return userDisplayName(s.users.users[sender.i('user_id')]);
  return s.chats[sender.i('chat_id')]?.s('title') ?? '';
}

bool isPrivateChat(Json chat) => chat.o('type')?.type == 'chatTypePrivate' || chat.o('type')?.type == 'chatTypeSecret';
bool isChannelChat(Json chat) => chat.o('type')?.type == 'chatTypeSupergroup' && (chat.o('type')?.b('is_channel') ?? false);
bool isGroupChat(Json chat) => chat.o('type')?.type == 'chatTypeBasicGroup' || (chat.o('type')?.type == 'chatTypeSupergroup' && !isChannelChat(chat));

int privateUserId(Json chat) => isPrivateChat(chat) ? chat.o('type')!.i('user_id') : 0;

bool isBotChat(Session s, Json chat) => s.users.users[privateUserId(chat)]?.o('type')?.type == 'userTypeBot';

bool isSecretChat(Json chat) => chat.o('type')?.type == 'chatTypeSecret';

/// `secretChatStatePending` / `Ready` / `Closed`, or '' for ordinary chats.
String secretChatState(Session s, Json chat) =>
    isSecretChat(chat) ? (s.users.secretChats[chat.o('type')!.i('secret_chat_id')]?.o('state')?.type ?? 'secretChatStatePending') : '';

bool isSavedMessages(Session s, Json chat) => !isSecretChat(chat) && privateUserId(chat) != 0 && privateUserId(chat) == s.users.myId;

String chatTitle(Session s, Json chat) => isSavedMessages(s, chat) ? tr('收藏夹') : (chat.s('title').isEmpty ? tr('已注销账号') : chat.s('title'));

bool isChatMuted(Session s, Json chat) => s.chats.isMuted(chat);

String userStatusText(Json? user) {
  if (user == null) return '';
  if (user.o('type')?.type == 'userTypeBot') return tr('机器人');
  final st = user.o('status');
  switch (st?.type) {
    case 'userStatusOnline':
      return tr('在线');
    case 'userStatusOffline':
      final t = st!.i('was_online');
      return t == 0 ? tr('离线') : tr('最后上线 {formatListDate}', {'formatListDate': formatListDate(t)});
    case 'userStatusRecently':
      return tr('最近上线过');
    case 'userStatusLastWeek':
      return tr('一周内上线过');
    case 'userStatusLastMonth':
      return tr('一个月内上线过');
    default:
      return tr('很久没有上线');
  }
}

bool isUserOnline(Json? user) => user?.o('status')?.type == 'userStatusOnline';

const _avatarColors = [Color(0xFFE17076), Color(0xFFFAA774), Color(0xFFA695E7), Color(0xFF7BC862), Color(0xFF6EC9CB), Color(0xFF65AADD), Color(0xFFEE7AAE)];

Color avatarColor(int id) => _avatarColors[id.abs() % _avatarColors.length];

String initialsOf(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  String first(String s) => String.fromCharCodes(s.runes.take(1));
  // CJK names read best as a single character.
  if (parts.length == 1 || parts[0].runes.first >= 0x2E80) return first(parts[0]).toUpperCase();
  return (first(parts[0]) + first(parts[1])).toUpperCase();
}

// ---------- Dates, sizes ----------

String _two(int n) => n.toString().padLeft(2, '0');

String formatTime(int unix) {
  final d = DateTime.fromMillisecondsSinceEpoch(unix * 1000);
  return '${_two(d.hour)}:${_two(d.minute)}';
}

List<String> get _weekdays => [tr('周一'), tr('周二'), tr('周三'), tr('周四'), tr('周五'), tr('周六'), tr('周日')];

const _monthsEn = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

// Date patterns rather than words.
// l10n:off
/// "3月5日", "Mar 5", "3월 5일".
String formatMonthDay(DateTime d) => switch (L10n.current) {
  AppLanguage.en => '${_monthsEn[d.month - 1]} ${d.day}',
  AppLanguage.ko => '${d.month}월 ${d.day}일',
  _ => '${d.month}月${d.day}日',
};

/// "2025年3月5日", "Mar 5, 2025", "2025년 3월 5일".
String formatYearMonthDay(DateTime d) => switch (L10n.current) {
  AppLanguage.en => '${_monthsEn[d.month - 1]} ${d.day}, ${d.year}',
  AppLanguage.ko => '${d.year}년 ${d.month}월 ${d.day}일',
  _ => '${d.year}年${d.month}月${d.day}日',
};

// l10n:on

/// Compact date for chat lists: time today, weekday this week, date otherwise.
String formatListDate(int unix) {
  if (unix == 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(unix * 1000);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = today.difference(day).inDays;
  if (diff <= 0) return formatTime(unix);
  if (diff == 1) return tr('昨天');
  if (diff < 7) return _weekdays[d.weekday - 1];
  if (d.year == now.year) return formatMonthDay(d);
  return '${d.year}/${d.month}/${d.day}';
}

String formatDayHeader(int unix) {
  final d = DateTime.fromMillisecondsSinceEpoch(unix * 1000);
  final now = DateTime.now();
  final diff = DateTime(now.year, now.month, now.day).difference(DateTime(d.year, d.month, d.day)).inDays;
  if (diff == 0) return tr('今天');
  if (diff == 1) return tr('昨天');
  if (d.year != now.year) return formatYearMonthDay(d);
  final weekday = _weekdays[d.weekday - 1];
  return L10n.current == AppLanguage.en ? '$weekday, ${formatMonthDay(d)}' : '${formatMonthDay(d)} $weekday';
}

String formatFullDate(int unix) {
  final d = DateTime.fromMillisecondsSinceEpoch(unix * 1000);
  return '${d.year}-${_two(d.month)}-${_two(d.day)} ${_two(d.hour)}:${_two(d.minute)}';
}

bool sameDay(int a, int b) {
  final x = DateTime.fromMillisecondsSinceEpoch(a * 1000);
  final y = DateTime.fromMillisecondsSinceEpoch(b * 1000);
  return x.year == y.year && x.month == y.month && x.day == y.day;
}

String formatDuration(int seconds) {
  final h = seconds ~/ 3600, m = (seconds % 3600) ~/ 60, s = seconds % 60;
  return h > 0 ? '$h:${_two(m)}:${_two(s)}' : '$m:${_two(s)}';
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

/// "1.2万 位成员", "1.2K members": how many are in a group, or follow a channel.
String memberCountText(int n, {required bool channel}) =>
    channel ? tr('{count} 位订阅者', {'count': formatCount(n), 'n': n}) : tr('{count} 位成员', {'count': formatCount(n), 'n': n});

String formatCount(int n) {
  if (n < 1000) return '$n';
  // English counts in thousands and millions; Chinese, Japanese and Korean in
  // ten thousands (万) and hundred millions (亿).
  if (L10n.current == AppLanguage.en) {
    if (n < 1000000) return '${(n / 1000).toStringAsFixed(1)}K';
    return n < 1000000000 ? '${(n / 1000000).toStringAsFixed(1)}M' : '${(n / 1000000000).toStringAsFixed(1)}B';
  }
  if (n < 10000) return '${(n / 1000).toStringAsFixed(1)}K';
  if (n < 100000000) return tr('{v}万', {'v': (n / 10000).toStringAsFixed(1)});
  return tr('{v}亿', {'v': (n / 100000000).toStringAsFixed(1)});
}

// ---------- Message content ----------

/// Text a message carries (its text or caption), or '' for pure media/service messages.
String contentText(Json? content) {
  if (content == null) return '';
  switch (content.type) {
    case 'messageText':
      return content.o('text')?.s('text') ?? '';
    case 'messagePoll':
      return content.o('poll')?.o('question')?.s('text') ?? '';
    case 'messageAnimatedEmoji':
      return content.s('emoji');
    case 'messageGift':
    case 'messageUpgradedGift':
      return content.o('text')?.s('text') ?? '';
    case 'messageRichMessage':
      return richMessageText(content.o('message'));
    default:
      return content.o('caption')?.s('text') ?? '';
  }
}

Json? contentFormattedText(Json? content) {
  if (content == null) return null;
  if (content.type == 'messageText') return content.o('text');
  // A gift's note is its text; the card shows the gift itself.
  if (content.type == 'messageGift' || content.type == 'messageUpgradedGift') return content.o('text');
  if (content.type == 'messageRichMessage') {
    return {'@type': 'formattedText', 'text': richMessageText(content.o('message')), 'entities': const <Object>[]};
  }
  return content.o('caption');
}

/// The plain text of a rich message (an Instant View-like page): its blocks one
/// per line, formatting dropped.
String richMessageText(Json? rich) {
  final out = StringBuffer();
  void walk(Object? node) {
    if (node is List) {
      for (final n in node) {
        walk(n);
      }
    } else if (node is Map) {
      final type = node['@type'];
      if (type == 'richTextPlain') {
        out.write(node['text'] ?? '');
        return;
      }
      for (final v in node.values) {
        walk(v);
      }
      if (type is String && type.startsWith('pageBlock') && !out.toString().endsWith('\n')) out.write('\n');
    }
  }

  walk(rich?['blocks']);
  return out.toString().replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

/// A price in a currency's smallest unit (cents, yen…) written out, e.g. "12.50 USD";
/// Telegram Stars (XTR) are whole.
String formatPrice(String currency, int amount) {
  const noDecimals = {'XTR', 'JPY', 'KRW', 'VND', 'CLP', 'ISK', 'UGX', 'XAF', 'XOF', 'KMF', 'GNF', 'PYG', 'RWF', 'VUV', 'BIF', 'DJF'};
  const threeDecimals = {'BHD', 'JOD', 'KWD', 'OMR', 'TND'};
  if (currency == 'XTR') return tr('{amount} 颗星星', {'amount': amount});
  final digits = noDecimals.contains(currency) ? 0 : (threeDecimals.contains(currency) ? 3 : 2);
  var unit = 1;
  for (var i = 0; i < digits; i++) {
    unit *= 10;
  }
  return '${(amount / unit).toStringAsFixed(digits)} $currency';
}

/// Short tag for a non-text message, e.g. `[图片]`.
String contentTag(Json content) {
  switch (content.type) {
    case 'messagePhoto':
      return tr('[图片]');
    case 'messageVideo':
      return tr('[视频]');
    case 'messageAnimation':
      return '[GIF]';
    case 'messageAudio':
      final a = content.o('audio');
      final title = a == null ? '' : '${a.s('performer')} ${a.s('title')}'.trim();
      return title.isEmpty ? tr('[音频]') : tr('[音频] {title}', {'title': title});
    case 'messageDocument':
      return tr('[文件] {v}', {'v': content.o('document')?.s('file_name') ?? ''}).trim();
    case 'messageSticker':
      return tr('{v} [贴纸]', {'v': content.o('sticker')?.s('emoji') ?? ''}).trim();
    case 'messageVoiceNote':
      return tr('[语音]');
    case 'messageVideoNote':
      return tr('[视频留言]');
    case 'messageLocation':
    case 'messageLiveLocation':
    case 'messageVenue':
      return tr('[位置]');
    case 'messageContact':
      return tr('[联系人]');
    case 'messagePoll':
      return tr('[投票]');
    case 'messageDice':
      return content.s('emoji');
    case 'messageGame':
      return tr('[游戏] {v}', {'v': content.o('game')?.s('title') ?? ''}).trim();
    case 'messageInvoice':
      return tr('[账单] {v}', {'v': content.o('product_info')?.s('title') ?? ''}).trim();
    case 'messageStory':
      return tr('[快拍]');
    case 'messageCall':
      return content.b('is_video') ? tr('[视频通话]') : tr('[语音通话]');
    case 'messagePaidMedia':
      return tr('[付费内容]');
    case 'messageChecklist':
      return tr('[清单]');
    case 'messageRichMessage':
      return tr('[富文本消息]');
    case 'messageGiveaway':
      return tr('[抽奖]');
    case 'messageGiveawayWinners':
      return tr('[抽奖结果]');
    case 'messageGift':
    case 'messageUpgradedGift':
      return tr('[礼物]');
    case 'messageExpiredPhoto':
    case 'messageExpiredVideo':
    case 'messageExpiredVoiceNote':
    case 'messageExpiredVideoNote':
      return tr('[已过期的内容]');
    case 'messageUnsupported':
      return tr('[此版本暂不支持的消息]');
  }
  return '';
}

/// Returns text for service messages (joins, title changes...), or null for normal ones.
String? serviceText(Session s, Json message) {
  final c = message.o('content');
  if (c == null) return null;
  final actor = message.b('is_outgoing') ? tr('你') : senderName(s, message.o('sender_id'));
  String names(List<int> ids) => listJoin(ids.map((id) => userDisplayName(s.users.users[id])));
  switch (c.type) {
    case 'messageChatAddMembers':
      final ids = c.li('member_user_ids');
      if (ids.length == 1 && ids.first == senderIdOf(message.o('sender_id'))) return tr('{actor} 加入了群组', {'actor': actor});
      return tr('{actor} 邀请了 {names}', {'actor': actor, 'names': names(ids)});
    case 'messageChatJoinByLink':
      return tr('{actor} 通过邀请链接加入了群组', {'actor': actor});
    case 'messageChatJoinByRequest':
      return tr('{actor} 的入群申请已通过', {'actor': actor});
    case 'messageChatDeleteMember':
      final id = c.i('user_id');
      if (id == senderIdOf(message.o('sender_id'))) return tr('{actor} 退出了群组', {'actor': actor});
      return tr('{actor} 移除了 {names}', {
        'actor': actor,
        'names': names([id]),
      });
    case 'messageChatChangeTitle':
      return tr('{actor} 将名称改为「{title}」', {'actor': actor, 'title': c.s('title')});
    case 'messageChatChangePhoto':
      return tr('{actor} 更换了头像', {'actor': actor});
    case 'messageChatDeletePhoto':
      return tr('{actor} 移除了头像', {'actor': actor});
    case 'messageBasicGroupChatCreate':
    case 'messageSupergroupChatCreate':
      return message.b('is_channel_post') ? tr('频道已创建') : tr('{actor} 创建了群组「{title}」', {'actor': actor, 'title': c.s('title')});
    case 'messagePinMessage':
      return tr('{actor} 置顶了一条消息', {'actor': actor});
    case 'messageScreenshotTaken':
      return tr('{actor} 截取了屏幕', {'actor': actor});
    case 'messageChatSetMessageAutoDeleteTime':
      final t = c.i('message_auto_delete_time');
      final chat = s.chats[message.i('chat_id')];
      if (chat != null && isSecretChat(chat)) {
        return t == 0 ? tr('{actor} 关闭了阅后即焚', {'actor': actor}) : tr('{actor} 设置消息在阅读 {ttlText} 后消失', {'actor': actor, 'ttlText': ttlText(t)});
      }
      return t == 0 ? tr('{actor} 关闭了自动删除', {'actor': actor}) : tr('{actor} 设置消息在 {ttlText} 后自动删除', {'actor': actor, 'ttlText': ttlText(t)});
    case 'messageContactRegistered':
      return tr('{actor} 加入了 Telegram', {'actor': actor});
    case 'messageChatUpgradeTo':
    case 'messageChatUpgradeFrom':
      return tr('群组已升级为超级群组');
    case 'messageForumTopicCreated':
      return tr('{actor} 创建了话题「{name}」', {'actor': actor, 'name': c.s('name')});
    case 'messageForumTopicEdited':
      if (c.s('name').isNotEmpty) return tr('{actor} 把话题改名为「{name}」', {'actor': actor, 'name': c.s('name')});
      return tr('{actor} 修改了话题', {'actor': actor});
    case 'messageForumTopicIsClosedToggled':
      return c.b('is_closed') ? tr('{actor} 关闭了话题', {'actor': actor}) : tr('{actor} 重新打开了话题', {'actor': actor});
    case 'messageForumTopicIsHiddenToggled':
      return c.b('is_hidden') ? tr('{actor} 隐藏了「常规」话题', {'actor': actor}) : tr('{actor} 显示了「常规」话题', {'actor': actor});
    case 'messageVideoChatStarted':
      return tr('{actor} 发起了语音聊天', {'actor': actor});
    case 'messageVideoChatEnded':
      return tr('语音聊天已结束（{formatDuration}）', {'formatDuration': formatDuration(c.i('duration'))});
    case 'messageVideoChatScheduled':
      return tr('{actor} 预约了语音聊天', {'actor': actor});
    case 'messageInviteVideoChatParticipants':
      return tr('{actor} 邀请成员加入语音聊天', {'actor': actor});
    case 'messageChatSetTheme':
      return tr('{actor} 更换了聊天主题', {'actor': actor});
    case 'messageChatSetBackground':
      return tr('{actor} 更换了聊天背景', {'actor': actor});
    case 'messageChatBoost':
      return tr('{actor} 助力了群组', {'actor': actor});
    case 'messageCustomServiceAction':
      return c.s('text');
    case 'messageGameScore':
      return tr('{actor} 在游戏中得到 {score} 分', {'actor': actor, 'score': c.i('score')});
    case 'messagePaymentSuccessful':
      final amount = formatPrice(c.s('currency'), c.i('total_amount'));
      final payee = s.chats[c.i('invoice_chat_id') == 0 ? message.i('chat_id') : c.i('invoice_chat_id')];
      if (payee == null) return tr('付款成功：{amount}', {'amount': amount});
      return tr('你向 {name} 支付了 {amount}', {'name': chatTitle(s, payee), 'amount': amount});
    case 'messageChatOwnerChanged':
    case 'messageChatOwnerLeft':
      return tr('群主已变更');
    case 'messageBotWriteAccessAllowed':
      return tr('你已允许该机器人给你发消息');
    case 'messageWebAppDataSent':
      return tr('已通过「{button}」把数据发给机器人', {'button': c.s('button_text')});
    case 'messageGiftedPremium':
    case 'messagePremiumGiftCode':
      return tr('{actor} 赠送了 Telegram Premium', {'actor': actor});
    case 'messageGiftedStars':
      return tr('{actor} 赠送了 {starCount} 颗星星', {'actor': actor, 'starCount': c.i('star_count')});
    case 'messageGiveawayCreated':
      return tr('{actor} 创建了抽奖', {'actor': actor});
    case 'messageGiveawayCompleted':
      final unclaimed = c.i('unclaimed_prize_count');
      return tr('抽奖已结束，共 {winnerCount} 位获奖者{v}', {
        'winnerCount': c.i('winner_count'),
        'v': unclaimed > 0 ? tr('，{unclaimed} 份奖品无人领取', {'unclaimed': unclaimed}) : '',
      });
    case 'messageProximityAlertTriggered':
      return tr('位置接近提醒');
    case 'messageSuggestProfilePhoto':
      return tr('{actor} 建议了一张头像', {'actor': actor});
    case 'messageChecklistTasksDone':
    case 'messageChecklistTasksAdded':
      return tr('{actor} 更新了清单', {'actor': actor});
    case 'messagePollOptionAdded':
    case 'messagePollOptionDeleted':
      return tr('{actor} 修改了投票选项', {'actor': actor});
    case 'messageChatHasProtectedContentToggled':
      return tr('{actor} 修改了内容保护设置', {'actor': actor});
  }
  return null;
}

/// A message lifetime in words: "30 秒", "1 小时", "1 周".
String ttlText(int seconds) {
  if (seconds < 60) return tr('{seconds} 秒', {'seconds': seconds});
  if (seconds >= 86400 * 7) return tr('{v} 周', {'v': seconds ~/ (86400 * 7)});
  if (seconds >= 86400) return tr('{v} 天', {'v': seconds ~/ 86400});
  if (seconds >= 3600) return tr('{v} 小时', {'v': seconds ~/ 3600});
  return tr('{v} 分钟', {'v': seconds ~/ 60});
}

/// One-line preview used by chat lists, reply headers and AI prompts.
String messagePreview(Session s, Json? message) {
  if (message == null) return '';
  final restriction = messageRestriction(s, message);
  if (restriction != null) return restriction;
  final service = serviceText(s, message);
  if (service != null) return service;
  final c = message.o('content');
  if (c == null) return '';
  final text = contentText(c).replaceAll('\n', ' ');
  final tag = c.type == 'messageText' || c.type == 'messageAnimatedEmoji' ? '' : contentTag(c);
  if (tag.isEmpty) return text;
  if (text.isEmpty || c.type == 'messagePoll') return c.type == 'messagePoll' ? '$tag $text' : tag;
  return '$tag $text';
}

String chatActionText(String action) {
  switch (action) {
    case 'chatActionTyping':
      return tr('正在输入…');
    case 'chatActionRecordingVoiceNote':
      return tr('正在录音…');
    case 'chatActionRecordingVideo':
    case 'chatActionRecordingVideoNote':
      return tr('正在录像…');
    case 'chatActionUploadingPhoto':
      return tr('正在发送图片…');
    case 'chatActionUploadingVideo':
    case 'chatActionUploadingVideoNote':
      return tr('正在发送视频…');
    case 'chatActionUploadingDocument':
      return tr('正在发送文件…');
    case 'chatActionUploadingVoiceNote':
      return tr('正在发送语音…');
    case 'chatActionChoosingSticker':
      return tr('正在选择贴纸…');
    default:
      return tr('正在输入…');
  }
}

String connectionText(String state) {
  switch (state) {
    case 'connectionStateWaitingForNetwork':
      return tr('等待网络…');
    case 'connectionStateConnectingToProxy':
      return tr('正在连接代理…');
    case 'connectionStateConnecting':
      return tr('连接中…');
    case 'connectionStateUpdating':
      return tr('更新中…');
    default:
      return '';
  }
}

/// Like [messagePreview] but keeps the whole text and its line breaks.
String messagePreviewFull(Session s, Json message) {
  final restriction = messageRestriction(s, message);
  if (restriction != null) return restriction;
  final service = serviceText(s, message);
  if (service != null) return service;
  final c = message.o('content');
  if (c == null) return '';
  final text = contentText(c);
  final tag = c.type == 'messageText' || c.type == 'messageAnimatedEmoji' ? '' : contentTag(c);
  return [if (tag.isNotEmpty) tag, if (text.isNotEmpty) text].join(' ');
}

/// A `birthdate` as words: 3月5日, 1990年3月5日 (and as the language has it).
String? birthdayText(Json? birthdate) {
  if (birthdate == null || birthdate.i('month') == 0) return null;
  final year = birthdate.i('year');
  final d = DateTime(year == 0 ? 2000 : year, birthdate.i('month'), birthdate.i('day'));
  return year == 0 ? formatMonthDay(d) : formatYearMonthDay(d);
}
