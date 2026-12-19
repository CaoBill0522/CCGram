import 'dart:async';
import 'dart:io';

import 'package:cupertino_http/cupertino_http.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';

import '../td/td_json.dart';
import '../l10n/l10n.dart';

/// What went wrong, in Chinese, with the reason and, where there is one, what to
/// do about it: for the snack bars and messages that report failed actions.
String describeError(Object e) => switch (e) {
  TdError() => describeTdError(e.code, e.message),
  // Its text carries the system's error code: "... [domain=NSURLErrorDomain, code=-1009]".
  NSErrorClientException() => describeNetworkError(int.tryParse(RegExp(r'code=(-?\d+)').firstMatch('$e')?.group(1) ?? '') ?? 0),
  GalException() => switch (e.type) {
    GalExceptionType.permissionDenied => tr('没有保存到相册的权限，请到系统「设置 → CCGram → 照片」里允许添加照片'),
    GalExceptionType.notEnoughSpace => tr('手机存储空间不足，清理一些空间后再试'),
    GalExceptionType.notSupportedFormat => tr('相册不支持这种文件格式，可以改用「保存到文件」'),
    GalExceptionType.unexpected => tr('系统相册没能保存这个文件，请稍后再试'),
  },
  TimeoutException() => tr('等了太久没有回应，网络可能不太好，请稍后再试'),
  HandshakeException() || TlsException() => tr('安全连接失败：对方的 HTTPS 证书有问题，或网络被拦截了'),
  SocketException() => tr('网络连接失败，请检查手机网络或代理设置'),
  HttpException() => tr('网络请求失败，请稍后再试'),
  FileSystemException(:final osError) => switch (osError?.errorCode) {
    28 => tr('手机存储空间不足，清理一些空间后再试'),
    13 || 1 => tr('系统不允许读写这个文件'),
    2 => tr('文件已经不存在了'),
    _ => tr('读写文件失败：{v}', {'v': osError?.message ?? e.message}),
  },
  PlatformException(:final code, :final message) => switch (code) {
    'camera_access_denied' || 'camera_denied' => tr('没有使用相机的权限，请到系统「设置 → CCGram」里打开相机'),
    'microphone_denied' => tr('没有麦克风权限，请到系统设置里允许 CCGram 使用麦克风'),
    'photo_access_denied' => tr('没有访问照片的权限，请到系统「设置 → CCGram → 照片」里允许访问'),
    _ => tr('系统没能完成这个操作：{v}', {'v': message ?? code}),
  },
  StateError(:final message) => message,
  _ => '$e',
};

/// A wait the server asks for, in words: "30 秒", "5 分钟", "2 小时 10 分钟".
String describeWait(int seconds) {
  if (seconds < 60) return tr('{seconds} 秒', {'seconds': seconds});
  final minutes = (seconds / 60).ceil();
  if (minutes < 60) return tr('{minutes} 分钟', {'minutes': minutes});
  final hours = seconds ~/ 3600;
  final rest = (seconds % 3600 / 60).ceil();
  if (hours < 24) {
    return rest == 0 || rest == 60 ? tr('{v} 小时', {'v': rest == 60 ? hours + 1 : hours}) : tr('{hours} 小时 {rest} 分钟', {'hours': hours, 'rest': rest});
  }
  final days = (seconds / 86400).ceil();
  return tr('{days} 天', {'days': days});
}

/// Errors from the system's networking (NSURLError codes), for requests made
/// outside Telegram, such as to an AI service.
String describeNetworkError(int code) => switch (code) {
  -1009 => tr('手机没有联网，请检查 Wi-Fi 或蜂窝网络'),
  -1001 => tr('连接超时：服务器很久没有回应'),
  -1003 => tr('找不到这个服务器，接口地址可能写错了'),
  -1004 => tr('连不上服务器：地址或端口不对，或者对方的服务没有运行'),
  -1005 => tr('网络连接中途断开了'),
  -1002 => tr('地址格式不对，请检查接口地址'),
  -1022 => tr('这个地址用的是不加密的 http，被系统拦截了，请改用 https'),
  -999 => tr('请求被取消了'),
  >= -1206 && <= -1200 => tr('安全连接失败：对方的 HTTPS 证书有问题，或网络被拦截了'),
  _ => tr('网络请求失败（错误码 {code}）', {'code': code}),
};

/// The number at the end of an error such as "FLOOD_WAIT_30".
int? _trailingNumber(String message, String prefix) => message.startsWith(prefix) ? int.tryParse(message.substring(prefix.length)) : null;

/// For an error TDLib returned: a Telegram server error ("USERNAME_OCCUPIED") or
/// one of TDLib's own, in English ("Message can't be deleted").
String describeTdError(int code, String message) {
  final m = message.trim();

  // ---- Waits ----
  final flood = _trailingNumber(m, 'FLOOD_WAIT_') ?? _trailingNumber(m, 'FLOOD_PREMIUM_WAIT_') ?? _trailingNumber(m, 'Too Many Requests: retry after ');
  if (flood != null) return tr('操作太频繁，Telegram 要求等 {describeWait} 后再试', {'describeWait': describeWait(flood)});
  if (m.startsWith('Too Many Requests')) return tr('操作太频繁，Telegram 暂时不接受这个请求，请过一会儿再试');
  final slow = _trailingNumber(m, 'SLOWMODE_WAIT_');
  if (slow != null) return tr('这个群开启了慢速模式，还要等 {describeWait} 才能再发消息', {'describeWait': describeWait(slow)});
  final fresh = _trailingNumber(m, 'SESSION_TOO_FRESH_');
  if (fresh != null) return tr('这台设备登录时间太短，为了防止账号被盗用，这项操作要再等 {describeWait} 才能做。也可以在登录较久的设备上操作', {'describeWait': describeWait(fresh)});
  final password = _trailingNumber(m, 'PASSWORD_TOO_FRESH_');
  if (password != null) return tr('两步验证密码刚设置或修改过，这项操作要再等 {describeWait} 才能做', {'describeWait': describeWait(password)});
  final paid = _trailingNumber(m, 'ALLOW_PAYMENT_REQUIRED_');
  if (paid != null || m == 'ALLOW_PAYMENT_REQUIRED') {
    return tr('对方设置了付费消息{v}，本应用不支持付款，请在官方客户端里给他发消息', {
      'v': paid == null ? '' : tr('（每条 {paid} 颗 Telegram Stars）', {'paid': paid}),
    });
  }

  // ---- New device ----
  // Telegram holds back some account changes for about a day after a device logs
  // in, so that someone who got into the account cannot lock its owner out.
  if (m.startsWith('FRESH_')) {
    final what = {
      'FRESH_RESET_AUTHORISATION_FORBIDDEN': tr('让其他设备下线、修改设备自动下线时间'),
      'FRESH_CHANGE_PHONE_FORBIDDEN': tr('更换手机号'),
      'FRESH_CHANGE_ADMINS_FORBIDDEN': tr('设置或撤销管理员'),
    };
    final action = what[m] ?? tr('这项操作');
    return tr('这台设备登录还不满 24 小时。为了防止账号被盗后被别人抢走，Telegram 暂时不允许在新登录的设备上{action}。请在登录较久的设备上操作，或过一天再试', {'action': action});
  }

  final twoStep = _trailingNumber(m, '2FA_CONFIRM_WAIT_');
  if (twoStep != null) return tr('这个账号开启了两步验证，为了防止账号被盗后被注销，要等 {describeWait} 才能注销', {'describeWait': describeWait(twoStep)});
  if (m.startsWith('STORY_SEND_FLOOD_WEEKLY_')) return tr('本周发的快拍已达上限，请过几天再试');
  if (m.startsWith('STORY_SEND_FLOOD_MONTHLY_')) return tr('本月发的快拍已达上限，请下个月再试');

  final known = _serverErrors[m];
  if (known != null) return known;

  // ---- TDLib's own ----
  for (final (pattern, text) in _localErrors) {
    if (pattern.hasMatch(m)) return text;
  }

  // ---- Anything else: say what kind of refusal it was, and keep the original ----
  return switch (code) {
    401 => tr('登录已失效，请重新登录（{m}）', {'m': m}),
    403 => tr('没有权限做这个操作（{m}）', {'m': m}),
    406 => tr('Telegram 暂时不允许这个操作（{m}）', {'m': m}),
    420 || 429 => tr('操作太频繁，请过一会儿再试（{m}）', {'m': m}),
    >= 500 => tr('Telegram 服务器暂时出错，请稍后再试（{m}）', {'m': m}),
    _ => tr('操作没有成功：Telegram 返回 {m}', {'m': m}),
  };
}

Map<String, String> get _serverErrors => {
  // ---- Login ----
  'PHONE_NUMBER_INVALID': tr('手机号格式不正确，请检查国家或地区代码和号码'),
  'PHONE_CODE_INVALID': tr('验证码不正确'),
  'PHONE_CODE_EMPTY': tr('请输入验证码'),
  'PHONE_CODE_EXPIRED': tr('验证码已过期，请重新获取'),
  'PHONE_NUMBER_BANNED': tr('这个手机号已被 Telegram 封禁，无法登录'),
  'PHONE_NUMBER_FLOOD': tr('这个手机号短时间内请求验证码太多次，Telegram 暂时不再发送，请过几个小时再试'),
  'PHONE_NUMBER_UNOCCUPIED': tr('这个手机号还没有注册 Telegram'),
  'PHONE_NUMBER_OCCUPIED': tr('这个手机号已经被另一个 Telegram 账号使用'),
  'PHONE_NUMBER_APP_SIGNUP_FORBIDDEN': tr('这个手机号不能在本应用里注册新账号，请先用官方客户端注册'),
  'PHONE_PASSWORD_FLOOD': tr('两步验证密码输错太多次，请过一段时间再试'),
  'PASSWORD_HASH_INVALID': tr('两步验证密码不正确'),
  'PASSWORD_MISSING': tr('这项操作需要先开启两步验证'),
  'PASSWORD_EMPTY': tr('密码不能为空'),
  'PASSWORD_RECOVERY_NA': tr('这个账号没有设置恢复邮箱，无法通过邮件找回密码'),
  'PASSWORD_RECOVERY_EXPIRED': tr('找回密码的验证码已过期，请重新发送'),
  'SRP_PASSWORD_CHANGED': tr('两步验证密码刚在别的设备上改过，请输入新密码'),
  'SRP_ID_INVALID': tr('密码验证已失效，请重新输入'),
  'NEW_SALT_INVALID': tr('新密码没能设置成功，请重试'),
  'NEW_SETTINGS_INVALID': tr('新密码没能设置成功，请重试'),
  'CODE_INVALID': tr('邮件验证码不正确'),
  'EMAIL_UNCONFIRMED': tr('恢复邮箱还没有验证，请输入邮件里的验证码'),
  'EMAIL_HASH_EXPIRED': tr('邮箱验证已过期，请重新发送验证码'),
  'EMAIL_INVALID': tr('邮箱地址不正确'),
  'AUTH_TOKEN_EXPIRED': tr('二维码已过期，请等它刷新后重新扫码'),
  'AUTH_TOKEN_INVALID': tr('二维码无效，请等它刷新后重新扫码'),
  'AUTH_TOKEN_ALREADY_ACCEPTED': tr('这个二维码已经被扫过了'),
  'AUTH_KEY_UNREGISTERED': tr('登录已失效（可能在其他设备上被下线了），请重新登录'),
  'SESSION_REVOKED': tr('这台设备已被下线，请重新登录'),
  'SESSION_EXPIRED': tr('登录已过期，请重新登录'),
  'USER_DEACTIVATED': tr('这个账号已被注销'),
  'USER_DEACTIVATED_BAN': tr('这个账号已被 Telegram 封禁'),
  'API_ID_INVALID': tr('api_id 或 api_hash 无效，请检查配置'),
  'API_ID_PUBLISHED_FLOOD': tr('这个 api_id 已被 Telegram 限制，请换成自己申请的 api_id'),

  // ---- Limits on the account ----
  'PEER_FLOOD': tr('你的账号因为短时间内给陌生人发了太多消息，被 Telegram 限制为只能联系已互存的联系人。可以在官方客户端里找 @SpamBot 查看和申诉'),
  'USER_RESTRICTED': tr('你的账号被 Telegram 限制了（通常是被举报发送垃圾消息），暂时不能这样做。可以在官方客户端里找 @SpamBot 查看和申诉'),
  'USER_BANNED_IN_CHANNEL': tr('你的账号被限制在公开群组和频道里发言（通常是被举报发送垃圾消息），可以在官方客户端里找 @SpamBot 申诉'),
  'PREMIUM_ACCOUNT_REQUIRED': tr('这项功能需要 Telegram Premium'),
  'PRIVACY_PREMIUM_REQUIRED': tr('对方设置了只接收 Telegram Premium 用户的消息'),
  // ---- Limits and refusals a correct screen can still run into ----
  'PINNED_DIALOGS_TOO_MUCH': tr('置顶的对话已达上限，请先取消置顶一个再试'),
  'PINNED_TOO_MUCH': tr('置顶的话题已达上限，请先取消置顶一个再试'),
  'DIALOG_FILTERS_TOO_MUCH': tr('文件夹数量已达上限，请先删除一个再试'),
  'FILTER_INCLUDE_EMPTY': tr('文件夹里至少要有一个对话'),
  'FILTER_TITLE_EMPTY': tr('请给文件夹起个名字'),
  'CHATLISTS_TOO_MUCH': tr('你添加的共享文件夹已达上限，请先移除一个再试'),
  'INVITES_TOO_MUCH': tr('这个文件夹的邀请链接已达上限，请先删除一个再试'),
  'SCHEDULE_TOO_MUCH': tr('这个对话里的定时消息已达上限（100 条），请先发送或删除一些'),
  'SCHEDULE_DATE_TOO_LATE': tr('定时发送的时间太远了，最多只能定在一年内'),
  'SCHEDULE_DATE_INVALID': tr('定时发送的时间不正确，请重新选择'),
  'SCHEDULE_STATUS_PRIVATE': tr('对方隐藏了在线状态，不能设置「上线时发送」'),
  'QUICK_REPLIES_TOO_MUCH': tr('快捷回复已达上限，请先删除一些'),
  'MULTI_MEDIA_TOO_LONG': tr('一次最多发送 10 个照片或视频'),
  'BOTS_TOO_MUCH': tr('这个群里的机器人已达上限'),
  'CHATLINKS_TOO_MUCH': tr('对话链接已达上限，请先删除一个再试'),
  'STORIES_TOO_MUCH': tr('同时展示的快拍已达上限，请先删除一些旧的'),
  'USERS_TOO_FEW': tr('人数不够，请至少再选一位成员'),
  'CHANNEL_TOO_BIG': tr('这个群组或频道成员太多，不能直接删除，请联系 Telegram 支持'),
  'CHANNEL_TOO_LARGE': tr('这个群组或频道成员太多，不能直接删除，请联系 Telegram 支持'),
  'SEND_AS_PEER_INVALID': tr('不能以这个身份发言'),
  'PIN_RESTRICTED': tr('这里不能置顶消息'),
  'TRANSLATE_REQ_QUOTA_EXCEEDED': tr('翻译次数已达上限，请稍后再试'),
  'TRANSCRIPTION_FAILED': tr('语音转文字失败，请稍后再试'),
  'SEARCH_QUERY_EMPTY': tr('请输入要搜索的内容'),
  'BALANCE_TOO_LOW': tr('Telegram Stars 余额不足'),
  'BOOSTS_REQUIRED': tr('这项功能需要群组或频道达到更高的助力等级'),
  'TTL_PERIOD_INVALID': tr('自动删除的时间不正确'),
  'REPLY_MESSAGE_ID_INVALID': tr('回复的那条消息已经不存在了'),
  'QUOTE_TEXT_INVALID': tr('引用的文字和原消息对不上，原消息可能被编辑过'),
  'USER_ALREADY_INVITED': tr('已经邀请过这位用户了'),
  'HIDE_REQUESTER_MISSING': tr('这条加入申请已经被处理过了'),
  'ADMIN_RIGHTS_EMPTY': tr('请至少选择一项管理员权限'),
  'CHAT_MEMBER_ADD_FAILED': tr('没能把成员加进来，请稍后再试'),
  'MEGAGROUP_REQUIRED': tr('这项操作只能在超级群组里进行'),
  'TOPIC_NOT_MODIFIED': tr('话题没有变化'),
  'TOPIC_TITLE_EMPTY': tr('请输入话题名称'),
  'EXPIRE_DATE_INVALID': tr('邀请链接的有效期不正确'),
  'USAGE_LIMIT_INVALID': tr('邀请链接的人数上限不正确'),
  'GROUPCALL_FORBIDDEN': tr('这个语音聊天已经结束了'),
  'GROUPCALL_ALREADY_DISCARDED': tr('这个语音聊天已经结束了'),
  'GROUPCALL_JOIN_MISSING': tr('你还没有加入这个语音聊天'),
  'GROUPCALL_ANONYMOUS_FORBIDDEN': tr('匿名管理员不能发起语音聊天'),
  'JOIN_AS_PEER_INVALID': tr('不能以这个身份加入语音聊天'),
  'FROZEN_METHOD_INVALID': tr('这个账号已被 Telegram 冻结，暂时不能进行这项操作'),
  'SENSITIVE_CHANGE_FORBIDDEN': tr('为了账号安全，Telegram 暂时不允许修改这项设置，请过几天再试'),
  'EMAIL_NOT_ALLOWED': tr('这个邮箱不能使用，请换一个'),
  'SEND_CODE_UNAVAILABLE': tr('没有别的方式可以再发验证码了，请过一段时间再试'),
  'BIRTHDAY_INVALID': tr('生日日期不正确'),
  'CHANNELS_TOO_MUCH': tr('你加入的群组和频道已达上限（普通账号 500 个），请先退出一些再试'),
  'CHANNELS_ADMIN_PUBLIC_TOO_MUCH': tr('你管理的公开群组和频道已达上限，请先把其中一些改为私有'),

  // ---- Profile ----
  'USERNAME_INVALID': tr('用户名格式不正确：只能用英文字母、数字和下划线，长度 5 到 32 位，并以字母开头'),
  'USERNAME_OCCUPIED': tr('这个用户名已经被别人用了'),
  'USERNAME_PURCHASE_AVAILABLE': tr('这个用户名已被占用，只能在 Fragment 平台购买'),
  'USERNAME_NOT_MODIFIED': tr('用户名没有变化'),
  'USERNAME_NOT_OCCUPIED': tr('没有人使用这个用户名'),
  'USERNAMES_ACTIVE_TOO_MUCH': tr('同时启用的用户名太多了'),
  'FIRSTNAME_INVALID': tr('名字不能为空，也不能太长'),
  'LASTNAME_INVALID': tr('姓氏太长或包含不允许的字符'),
  'ABOUT_TOO_LONG': tr('简介太长了：普通账号最多 70 个字，Premium 账号 140 个字'),
  'PHOTO_CROP_SIZE_SMALL': tr('图片太小了，请换一张更大的'),
  'PHOTO_INVALID_DIMENSIONS': tr('图片的宽高比例不符合要求，请换一张'),
  'PHOTO_EXT_INVALID': tr('不支持这种图片格式'),
  'PHOTO_INVALID': tr('图片无效，请换一张'),
  'PHOTO_FILE_MISSING': tr('图片还没有上传完，请重试'),
  'IMAGE_PROCESS_FAILED': tr('Telegram 无法处理这张图片，请换一张'),
  'VIDEO_FILE_INVALID': tr('视频无效，请换一个'),
  'TTL_DAYS_INVALID': tr('不支持这个时间长度'),
  'PRIVACY_TOO_LONG': tr('例外名单里的人太多了'),
  'PRIVACY_KEY_INVALID': tr('这项隐私设置无效'),
  'PRIVACY_VALUE_INVALID': tr('这项隐私设置无效'),

  // ---- People ----
  'CONTACT_ID_INVALID': tr('这个人无法添加为联系人'),
  'CONTACT_NAME_EMPTY': tr('联系人的名字不能为空'),
  'USER_ID_INVALID': tr('找不到这个用户'),
  'INPUT_USER_DEACTIVATED': tr('对方已经注销了账号'),
  'USER_IS_BLOCKED': tr('对方把你拉黑了，无法这样做'),
  'YOU_BLOCKED_USER': tr('你已经拉黑了对方，请先在对方资料页解除拉黑'),
  'USER_IS_BOT': tr('不能对机器人这样做'),
  'USER_PRIVACY_RESTRICTED': tr('对方的隐私设置不允许这样做（比如不让陌生人拉他进群，或不接陌生人的电话）'),
  'USER_NOT_MUTUAL_CONTACT': tr('对方没有把你存为联系人，所以不能直接把他拉进来，可以把邀请链接发给他'),
  'USER_CHANNELS_TOO_MUCH': tr('对方加入的群组和频道已达上限，无法再加入'),
  'VOICE_MESSAGES_FORBIDDEN': tr('对方设置了不接收语音消息和视频消息'),

  // ---- Groups and channels ----
  'CHAT_ADMIN_REQUIRED': tr('需要是管理员，并且有相应的权限，才能这样做'),
  'CHAT_ADMIN_INVITE_REQUIRED': tr('你没有邀请成员的权限'),
  'RIGHT_FORBIDDEN': tr('不能给别人你自己都没有的权限'),
  'USER_ADMIN_INVALID': tr('你没有权限修改这位成员：只能管理由你任命的管理员'),
  'USER_CREATOR': tr('你是这个群组或频道的创建者，不能退出，可以先转让或解散'),
  'ADMINS_TOO_MUCH': tr('管理员数量已达上限'),
  'ADMIN_RANK_INVALID': tr('管理员头衔最多 16 个字'),
  'ADMIN_RANK_EMOJI_NOT_ALLOWED': tr('管理员头衔里不能有表情符号'),
  'USER_ALREADY_PARTICIPANT': tr('已经是成员了'),
  'USER_NOT_PARTICIPANT': tr('不是这个群组或频道的成员'),
  'USER_KICKED': tr('对方已被移出并封禁在这个群，需要先解除封禁才能再拉进来'),
  'USER_BOT': tr('机器人在频道里只能被设为管理员，不能作为普通成员添加'),
  'BOT_GROUPS_BLOCKED': tr('这个机器人不允许被加入群组'),
  'USERS_TOO_MUCH': tr('成员人数已达上限'),
  'CHAT_NOT_MODIFIED': tr('内容没有变化'),
  'CHAT_ABOUT_NOT_MODIFIED': tr('简介没有变化'),
  'CHAT_TITLE_EMPTY': tr('名称不能为空'),
  'CHAT_ABOUT_TOO_LONG': tr('简介太长了，最多 255 个字'),
  'CHANNEL_PRIVATE': tr('这是私有的群组或频道，你还没有加入，或已被移出'),
  'CHANNEL_INVALID': tr('这个群组或频道已经不存在，或你无法访问'),
  'CHAT_ID_INVALID': tr('这个对话已经不存在，或你无法访问'),
  'CHAT_INVALID': tr('这个对话已经不存在，或你无法访问'),
  'PEER_ID_INVALID': tr('这个对话已经不存在，或你无法访问'),
  'CHAT_RESTRICTED': tr('这个群组被 Telegram 限制了，无法这样做'),
  'INVITE_HASH_EXPIRED': tr('邀请链接已过期，或已被撤销'),
  'INVITE_HASH_INVALID': tr('邀请链接无效'),
  'INVITE_HASH_EMPTY': tr('邀请链接无效'),
  'INVITE_REQUEST_SENT': tr('已发送加入申请，等管理员批准后就能进入'),
  'INVITE_REQUEST_DECLINED': tr('加入申请被拒绝了'),
  'CHAT_INVITE_PERMANENT': tr('主邀请链接不能撤销，只能重新生成'),
  'BROADCAST_PUBLIC_VOTERS_FORBIDDEN': tr('频道里不能发起公开投票'),

  // ---- Sending ----
  'CHAT_WRITE_FORBIDDEN': tr('你在这里没有发言权限'),
  'CHAT_GUEST_SEND_FORBIDDEN': tr('要先加入这个群才能发言'),
  'CHAT_SEND_PLAIN_FORBIDDEN': tr('这个群禁止发送文字消息'),
  'CHAT_SEND_MEDIA_FORBIDDEN': tr('这个群禁止发送图片、视频等媒体'),
  'CHAT_SEND_PHOTOS_FORBIDDEN': tr('这个群禁止发送图片'),
  'CHAT_SEND_VIDEOS_FORBIDDEN': tr('这个群禁止发送视频'),
  'CHAT_SEND_DOCS_FORBIDDEN': tr('这个群禁止发送文件'),
  'CHAT_SEND_VOICES_FORBIDDEN': tr('这个群禁止发送语音消息'),
  'CHAT_SEND_AUDIOS_FORBIDDEN': tr('这个群禁止发送音乐'),
  'CHAT_SEND_ROUNDVIDEOS_FORBIDDEN': tr('这个群禁止发送视频消息'),
  'CHAT_SEND_STICKERS_FORBIDDEN': tr('这个群禁止发送贴纸'),
  'CHAT_SEND_GIFS_FORBIDDEN': tr('这个群禁止发送 GIF'),
  'CHAT_SEND_POLL_FORBIDDEN': tr('这个群禁止发起投票'),
  'CHAT_SEND_INLINE_FORBIDDEN': tr('这个群禁止使用内联机器人'),
  'CHAT_FORWARDS_RESTRICTED': tr('这里的内容被设置为禁止转发和保存'),
  'TOPIC_CLOSED': tr('这个话题已经关闭，不能再发言'),
  'TOPIC_DELETED': tr('这个话题已被删除'),
  'MESSAGE_TOO_LONG': tr('消息太长了，最多 4096 个字，请分成几条发送'),
  'MEDIA_CAPTION_TOO_LONG': tr('说明文字太长了，普通账号最多 1024 个字'),
  'MESSAGE_EMPTY': tr('消息不能为空'),
  'INPUT_TEXT_EMPTY': tr('消息不能为空'),
  'ENTITY_BOUNDS_INVALID': tr('消息里的格式标记有误，请去掉格式后再发'),
  'ENTITIES_TOO_LONG': tr('消息里的格式标记太多了'),
  'MEDIA_EMPTY': tr('文件无效，无法发送'),
  'MEDIA_INVALID': tr('文件无效，无法发送'),
  'GROUPED_MEDIA_INVALID': tr('这些文件不能放在一起作为相册发送'),
  'FILE_PARTS_INVALID': tr('文件上传出错，请重新发送'),
  'FILE_PART_INVALID': tr('文件上传出错，请重新发送'),
  'FILE_PART_LENGTH_INVALID': tr('文件上传出错，请重新发送'),
  'FILE_ID_INVALID': tr('这个文件已经不存在了'),
  'LOCATION_INVALID': tr('这个文件已经不存在了'),
  'FILE_REFERENCE_EXPIRED': tr('文件链接已过期，请重新打开对话后再试'),

  // ---- Messages ----
  'MESSAGE_NOT_MODIFIED': tr('内容没有变化'),
  'MESSAGE_ID_INVALID': tr('这条消息已经不存在了'),
  'MSG_ID_INVALID': tr('这条消息已经不存在了'),
  'MESSAGE_IDS_EMPTY': tr('没有选中消息'),
  'MESSAGE_DELETE_FORBIDDEN': tr('你没有权限删除这条消息'),
  'MESSAGE_EDIT_TIME_EXPIRED': tr('消息发出已超过 48 小时，不能再编辑了'),
  'MESSAGE_AUTHOR_REQUIRED': tr('只能编辑自己发的消息'),
  'MESSAGE_TOO_OLD': tr('这条消息太久了，不能再这样做'),
  'REACTION_INVALID': tr('这里不允许用这个表情回应'),
  'REACTIONS_TOO_MANY': tr('你在这条消息上的回应已达上限'),
  'MESSAGE_POLL_CLOSED': tr('投票已经结束了'),
  'REVOTE_NOT_ALLOWED': tr('这个投票不允许改票'),
  'POLL_VOTE_REQUIRED': tr('要先投票才能看到结果'),
  'POLL_ANSWERS_INVALID': tr('投票选项的数量不符合要求'),
  'POLL_OPTION_DUPLICATE': tr('投票选项不能重复'),
  'POLL_OPTION_INVALID': tr('投票选项不能为空，也不能太长'),

  // ---- Bots ----
  'BOT_RESPONSE_TIMEOUT': tr('机器人没有及时回应，请稍后再试'),
  'DATA_INVALID': tr('这个按钮已经失效了'),
  'BUTTON_DATA_INVALID': tr('这个按钮已经失效了'),
  'BOT_METHOD_INVALID': tr('机器人不支持这个操作'),
  'BOT_INVALID': tr('机器人不支持这个操作'),
  'URL_INVALID': tr('链接无效'),
  'BUTTON_URL_INVALID': tr('链接无效'),

  // ---- Stickers ----
  'STICKERSET_INVALID': tr('这个贴纸包不存在，或已被删除'),
  'STICKERS_TOO_MUCH': tr('已添加的贴纸包太多了，请先移除一些'),

  // ---- Calls and secret chats ----
  'CALL_PEER_INVALID': tr('无法呼叫对方'),
  'CALL_ALREADY_DECLINED': tr('对方已经挂断了'),
  'CALL_ALREADY_ACCEPTED': tr('通话已在别的设备上接听'),
  'CALL_OCCUPY_FAILED': tr('通话已在别的设备上处理'),
  'CALL_PROTOCOL_FLAGS_INVALID': tr('双方的通话方式不兼容'),
  'CALL_PROTOCOL_LAYER_INVALID': tr('双方的通话方式不兼容'),
  'PARTICIPANT_VERSION_OUTDATED': tr('对方的 Telegram 版本太旧，不支持通话'),
  'ENCRYPTION_DECLINED': tr('对方拒绝了私密聊天'),
  'ENCRYPTION_ALREADY_DECLINED': tr('这个私密聊天已经结束了'),
  'ENCRYPTION_ALREADY_ACCEPTED': tr('这个私密聊天已经在别的设备上接受了'),
  'ENCRYPTION_ID_INVALID': tr('这个私密聊天已失效'),

  // ---- Telegram's side ----
  'INTERNAL': tr('Telegram 服务器内部出错，请稍后再试'),
  'RPC_CALL_FAIL': tr('Telegram 服务器暂时出错，请稍后再试'),
  'RPC_MCGET_FAIL': tr('Telegram 服务器暂时出错，请稍后再试'),
  'TIMEOUT': tr('Telegram 服务器处理超时，请稍后再试'),
  'WORKER_BUSY_TOO_LONG_RETRY': tr('Telegram 服务器太忙了，请稍后再试'),
};

/// TDLib's own errors, in English, by pattern.
List<(RegExp, String)> get _localErrors => [
  (RegExp(r'^Request aborted'), tr('操作被取消了')),
  (RegExp(r'^Have no write access to the chat'), tr('你在这个对话里没有发言权限')),
  (RegExp(r"^(Have no access to the chat|Can't access the chat|Chat is not accessible|Chat not found)"), tr('无法访问这个对话：你可能已经退出或被移出，或对话已不存在')),
  (RegExp(r"^(Have no access to the user|Can't access the user|User not found)"), tr('无法访问这个用户，对方可能已经注销')),
  (RegExp(r'^Message( to \w+)? not found'), tr('这条消息已经不存在了')),
  (RegExp(r"^Message can't be deleted for everyone"), tr('这条消息只能为自己删除，不能为所有人删除')),
  (RegExp(r"^Message can't be deleted"), tr('这条消息不能删除')),
  (RegExp(r"^Message can't be edited"), tr('这条消息不能编辑：只能编辑自己发的、48 小时内的消息')),
  (RegExp(r"^Message can't be forwarded"), tr('这条消息不能转发，可能被设置为禁止转发')),
  (RegExp(r"^Message can't be pinned"), tr('这条消息不能置顶')),
  (RegExp(r"^Message can't be copied"), tr('这条消息不能复制')),
  (RegExp(r'^The maximum number of pinned chats exceeded'), tr('置顶的对话已达上限，请先取消置顶一个再试')),
  (RegExp(r'^The maximum number of included chats exceeded'), tr('这个文件夹里的对话已达上限，请先移除一些再试')),
  (RegExp(r'^The maximum number of excluded chats exceeded'), tr('这个文件夹排除的对话已达上限，请先移除一些再试')),
  (RegExp(r'^The maximum number of chat folders exceeded'), tr('文件夹数量已达上限，请先删除一个再试')),
  (RegExp(r'^Folder must contain at least 1 chat'), tr('文件夹里至少要有一个对话')),
  (RegExp(r'^Chat folders are not synchronized yet'), tr('文件夹还在同步，请稍后再试')),
  (RegExp(r"^The chat can't be pinned"), tr('这个对话不能置顶')),
  (RegExp(r"^Chat can't be archived"), tr('这个对话不能归档')),
  (RegExp(r'^File is too big'), tr('文件太大了，超过了 Telegram 的大小上限（普通账号 2 GB，Premium 4 GB）')),
  (RegExp(r'^Message caption is too long'), tr('说明文字太长了，普通账号最多 1024 个字')),
  (RegExp(r'^Too many messages to forward'), tr('一次最多转发 100 条消息')),
  (RegExp(r'^Too many messages to send as an album'), tr('一次最多发送 10 个照片或视频')),
  (RegExp(r'^Message has protected content'), tr('这条消息不能转发，可能被设置为禁止转发')),
  (RegExp(r'^The message was deleted'), tr('这条消息已经不存在了')),
  (RegExp(r'^Message is too old'), tr('这条消息太久了，不能再这样做')),
  (RegExp(r'^Poll has already been closed'), tr('投票已经结束了')),
  (RegExp(r"^Can't revote in the poll"), tr('这个投票不允许改票')),
  (RegExp(r"^Can't retract vote in the poll"), tr('这个投票不能撤回投票')),
  (RegExp(r'^User restricted receiving of (voice|video) note messages'), tr('对方设置了不接收语音消息和视频消息')),
  (RegExp(r'^The method is available only to Telegram Premium users'), tr('这项功能需要 Telegram Premium')),
  (RegExp(r'^Send date is too far in the future'), tr('定时发送的时间太远了，最多只能定在一年内')),
  (RegExp(r'^(Quick reply (shortcut|message) count exceeded|Too many local shortcuts created)'), tr('快捷回复已达上限，请先删除一些')),
  (RegExp(r'^Tried to send too many stories above daily limit'), tr('今天发的快拍已达上限，请明天再试')),
  (RegExp(r'^(Group call (already )?ended|Group call is not active|Video chat is finished)'), tr('这个语音聊天已经结束了')),
  (RegExp(r'^(Participant list is hidden in the chat|Member list is inaccessible|Administrator list is inaccessible)'), tr('这个群隐藏了成员列表')),
  (RegExp(r"^Can't remove chat owner"), tr('不能移除创建者')),
  (RegExp(r"^Can't (promote|restrict|promote or demote|unrestrict) self"), tr('不能对自己做这项操作')),
  (RegExp(r'^Need (creator|owner) rights'), tr('只有创建者才能做这项操作')),
  (RegExp(r'^Need (administrator rights|delete messages administrator right)'), tr('需要是管理员，并且有相应的权限，才能这样做')),
  (RegExp(r'^(Request timeout exceeded|Timeout expired)'), tr('等了太久没有回应，网络可能不太好，请稍后再试')),
  (RegExp(r"^(File download has failed or was canceled|The file can't be downloaded|Can't download or generate the file)"), tr('文件下载失败，请重试')),
  (RegExp(r'^(File was modified|File size has changed)'), tr('文件在发送过程中被改动了，请重新选择后再发')),
  (RegExp(r'^(Dimensions|Width|Height|Size) of the photo (is|are) too big'), tr('图片尺寸太大，请改用「文件」方式发送')),
  (RegExp(r'^Sticker set not found'), tr('这个贴纸包不存在，或已被删除')),
  (RegExp(r'^Translation failed'), tr('翻译失败，请稍后再试')),
  (RegExp(r'^(Please update client to continue|Application update is needed to log in)'), tr('当前版本太旧，请更新 CCGram 后再试')),
  (RegExp(r'^Chat is deactivated'), tr('这个群已经停用，可能已升级为超级群组')),
  (RegExp(r"^(Can't resend code|Authentication code can't be resend)"), tr('没有别的方式可以再发验证码了，请过一段时间再试')),
  (RegExp(r'^Message is too long'), tr('消息太长了，最多 4096 个字，请分成几条发送')),
  (RegExp(r'^(Message|Text) must be non-empty'), tr('消息不能为空')),
  (RegExp(r'^Not enough rights to send'), tr('你在这个群里没有发送这类内容的权限')),
  (RegExp(r'^Not enough rights to invite members'), tr('你没有邀请成员的权限')),
  (RegExp(r'^Not enough rights to change (chat title|chat photo|chat description)'), tr('你没有修改群组信息的权限')),
  (RegExp(r'^Not enough rights to manage chat invite link'), tr('你没有管理邀请链接的权限')),
  (RegExp(r'^Not enough rights to (restrict|delete participants)'), tr('你没有管理成员的权限')),
  (RegExp(r'^Not enough rights to manage pinned messages'), tr('你没有置顶消息的权限')),
  (RegExp(r'^Not enough rights to delete the chat'), tr('只有创建者才能解散这个群组或频道')),
  (RegExp(r'^Not enough rights to change (supergroup )?username'), tr('你没有修改公开链接的权限')),
  (RegExp(r'^(Not enough rights|Have not enough rights)'), tr('你在这里没有这项操作的权限')),
  (RegExp(r"^Can't block self"), tr('不能拉黑自己')),
  (RegExp(r"^Can't create secret chat with the user"), tr('无法和对方开始私密聊天')),
  (RegExp(r"^Can't add members to a (private|secret) chat"), tr('不能在私聊里添加成员，请先建一个群组')),
  (RegExp(r"^Can't choose more than 1 option in the poll"), tr('这个投票只能选一个选项')),
  (RegExp(r"^Can't answer closed poll"), tr('投票已经结束了')),
  (RegExp(r'^Bot can.t initiate conversation with a user'), tr('机器人不能主动给用户发消息')),
  (RegExp(r'^Have not enough Telegram Stars'), tr('Telegram Stars 余额不足')),
];
