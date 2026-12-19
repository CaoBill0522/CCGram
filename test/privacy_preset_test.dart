import 'package:ccgram/ui/settings/privacy_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the one-tap privacy setup', () {
    expect(privacyPresetLines(premium: false), [
      '手机号：没有人',
      '通过手机号找到我：我的联系人',
      '最后上线时间：所有人',
      '头像：所有人',
      '简介：所有人',
      '生日：我的联系人',
      '转发来源：所有人',
      '通话：我的联系人',
      '通话直连：我的联系人',
      '群组邀请：我的联系人',
    ]);
  });

  test('voice messages only with Premium, which is needed to set them', () {
    expect(privacyPresetLines(premium: true).last, '语音消息：所有人');
    expect(privacyPresetLines(premium: false).any((l) => l.startsWith('语音消息')), isFalse);
  });
}
