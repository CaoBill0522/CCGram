import 'dart:async';
import 'dart:io';

import 'package:ccgram/core/errors.dart';
import 'package:ccgram/td/td_json.dart';
import 'package:ccgram/ui/widgets/td_widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String td(String message, [int code = 400]) => describeError(TdError(code, message));

  test('waits are said in words', () {
    expect(describeWait(45), '45 秒');
    expect(describeWait(60), '1 分钟');
    expect(describeWait(3599), '1 小时');
    expect(describeWait(5400), '1 小时 30 分钟');
    expect(describeWait(86400), '1 天');
  });

  test('rate limits say how long to wait, however TDLib words them', () {
    expect(td('FLOOD_WAIT_45', 420), contains('45 秒'));
    expect(td('Too Many Requests: retry after 3600', 429), contains('1 小时'));
    expect(td('SLOWMODE_WAIT_30'), allOf(contains('慢速模式'), contains('30 秒')));
  });

  test('a new device is told why it may not manage other devices yet', () {
    final text = td('FRESH_RESET_AUTHORISATION_FORBIDDEN', 406);
    expect(text, contains('24 小时'));
    expect(text, contains('自动下线时间'));
    expect(text, contains('登录较久的设备'));
    expect(td('FRESH_CHANGE_PHONE_FORBIDDEN', 406), contains('更换手机号'));
    expect(td('FRESH_SOMETHING_NEW_FORBIDDEN', 406), contains('24 小时'));
    expect(td('SESSION_TOO_FRESH_7200', 400), contains('2 小时'));
  });

  test('server errors get their own reason', () {
    expect(td('USERNAME_OCCUPIED'), '这个用户名已经被别人用了');
    expect(td('PEER_FLOOD'), contains('@SpamBot'));
    expect(td('USER_PRIVACY_RESTRICTED', 403), contains('隐私设置'));
    expect(td('ALLOW_PAYMENT_REQUIRED_250'), contains('250 颗'));
  });

  test('TDLib\'s own errors are matched by their wording', () {
    expect(td("Message can't be deleted for everyone"), contains('只能为自己删除'));
    expect(td("Message can't be deleted"), '这条消息不能删除');
    expect(td('Not enough rights to send photos to the chat'), contains('没有发送这类内容的权限'));
    expect(td('Have no write access to the chat', 403), contains('没有发言权限'));
    expect(td('Chat not found'), contains('无法访问这个对话'));
    expect(td('The maximum number of pinned chats exceeded'), '置顶的对话已达上限，请先取消置顶一个再试');
    expect(td('The maximum number of included chats exceeded'), contains('文件夹里的对话已达上限'));
  });

  test('limits a correct screen can still run into are said in words', () {
    // From Telegram's servers.
    expect(td('PINNED_DIALOGS_TOO_MUCH'), contains('置顶的对话已达上限'));
    expect(td('DIALOG_FILTERS_TOO_MUCH'), contains('文件夹数量已达上限'));
    expect(td('SCHEDULE_TOO_MUCH'), contains('定时消息已达上限'));
    expect(td('MULTI_MEDIA_TOO_LONG'), contains('最多发送 10 个'));
    expect(td('2FA_CONFIRM_WAIT_604800'), allOf(contains('两步验证'), contains('7 天')));
    expect(td('STORY_SEND_FLOOD_WEEKLY_1700000000'), contains('本周'));
    expect(td('FROZEN_METHOD_INVALID'), contains('冻结'));
    // From TDLib, which checks some of them before asking the server.
    expect(td('The maximum number of chat folders exceeded'), contains('文件夹数量已达上限'));
    expect(td("The chat can't be pinned"), '这个对话不能置顶');
    expect(td('File is too big'), contains('文件太大了'));
    expect(td('Too many messages to forward'), contains('最多转发 100 条'));
    expect(td('User restricted receiving of voice note messages'), contains('不接收语音消息'));
    expect(td("Message has protected content and can't be forwarded"), contains('不能转发'));
    expect(td('Group call already ended'), contains('语音聊天已经结束'));
    expect(td("Can't promote self"), '不能对自己做这项操作');
    expect(td('Width of the photo is too big'), contains('图片尺寸太大'));
    expect(td('Request timeout exceeded'), contains('等了太久'));
  });

  test('an unknown error still says what kind it was, and keeps the original', () {
    expect(td('SOME_NEW_ERROR', 400), contains('SOME_NEW_ERROR'));
    expect(td('SOME_NEW_ERROR', 500), allOf(contains('服务器'), contains('SOME_NEW_ERROR')));
  });

  test('errors from outside Telegram', () {
    expect(describeError(TimeoutException('x')), contains('网络'));
    expect(describeError(const SocketException('x')), contains('网络连接失败'));
    expect(describeError(const FileSystemException('x', '/a', OSError('No space left on device', 28))), contains('存储空间不足'));
    expect(describeError(PlatformException(code: 'camera_access_denied')), contains('相机'));
    expect(describeError(StateError('无法生成图片')), '无法生成图片');
    expect(describeNetworkError(-1009), contains('没有联网'));
    expect(describeNetworkError(-1202), contains('证书'));
  });

  test('a toast stays long enough to read', () {
    expect(snackDuration('已复制'), lessThan(const Duration(seconds: 3)));
    final long = describeError(TdError(406, 'FRESH_RESET_AUTHORISATION_FORBIDDEN'));
    expect(snackDuration(long), greaterThanOrEqualTo(const Duration(seconds: 8)));
  });
}
