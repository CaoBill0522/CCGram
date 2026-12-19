import 'package:ccgram/core/push.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a private message names the sender', () {
    expect(chatIdOfPush({'from_id': '777000', 'msg_id': '5'}), 777000);
  });

  test('a basic group becomes a negative id', () {
    expect(chatIdOfPush({'chat_id': '20', 'from_id': '3'}), -20);
  });

  test('a channel or supergroup becomes a -100… id', () {
    expect(chatIdOfPush({'channel_id': '1234567890', 'from_id': '3'}), -1001234567890);
  });

  test('a push that is not about a chat gives nothing', () {
    expect(chatIdOfPush({}), isNull);
    expect(chatIdOfPush({'user_id': '1'}), isNull);
    expect(chatIdOfPush({'from_id': 'abc'}), isNull);
    expect(chatIdOfPush({'chat_id': '0'}), isNull);
  });
}
